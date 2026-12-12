import AppKit
import Combine

/// No background inventory. The menu action fixes the destination for one picker;
/// clicking a row consumes it before any asynchronous work can move a window.
@MainActor
final class OffscreenController {
    private let defaults: UserDefaults
    private let privacy: PreviewPrivacy
    private let reads = OperationQueue()
    private var subscriptions = Set<AnyCancellable>()
    private var generation: UInt = 0
    private var keepSize = false
    private var pending = 0
    private var notice: MoveUndoPanel?
    private(set) var panel: OffscreenPanel?
    private(set) var busy = false

    var catalog = OffscreenCatalog()
    var applications: () -> [WindowSearchApp] = { WindowSearchApp.current(frontOnly: false) }
    var hasAccess: () -> Bool = { Permissions.accessibilityReported }
    var idle: () -> Bool = { NSEvent.pressedMouseButtons == 0 }
    var displays: () -> [MoveDisplay] = MoveDisplay.connected
    var reservations: () -> [DockReservation] = { [] }
    var destination: () -> String? = {
        NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }.map(ScreenGeometry.displayKey)
    }
    var present: (OffscreenPanel) -> Void = { $0.makeKeyAndOrderFront(nil) }
    var feedback: (MoveUndoPanel) -> Void = { $0.orderFrontRegardless() }

    init(defaults: UserDefaults, privacy: PreviewPrivacy, workspace: NotificationCenter = NSWorkspace.shared.notificationCenter) {
        self.defaults = defaults
        self.privacy = privacy
        reads.qualityOfService = .userInitiated
        reads.maxConcurrentOperationCount = WindowSearchDefaults.concurrentReads
        privacy.invalidated.sink { [weak self] in self?.dismiss() }.store(in: &subscriptions)
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.willSleepNotification] {
            workspace.publisher(for: name).sink { [weak self] _ in self?.dismiss() }.store(in: &subscriptions)
        }
    }

    var available: Bool { defaults.offscreenEnabled && !privacy.rules.blocksPreviews }

    func settingsChanged() {
        if !available || defaults.offscreenKeepSize != keepSize { dismiss() }
    }

    private func clearList() {
        reads.cancelAllOperations()
        panel?.clear()
        panel = nil
    }

    func dismiss() {
        generation &+= 1
        clearList()
        notice?.orderOut(nil)
        notice = nil
    }

    private func area(on key: String) -> OffscreenArea? {
        OffscreenArea(displays: displays(), key: key, reservations: reservations())
    }

    private func valid(_ snapshot: OffscreenArea, app: WindowSearchApp? = nil) -> Bool {
        available && defaults.offscreenKeepSize == keepSize && hasAccess() &&
            privacy.rules == PreviewPrivacyRules(defaults) &&
            area(on: snapshot.destination.display.key) == snapshot &&
            snapshot.permits(privacy.policy(), app: app?.bundleID)
    }

    func show() {
        guard !busy else { return }
        dismiss()
        guard available, let key = destination(), let snapshot = area(on: key),
              let frame = SearchPanel.placement(in: snapshot.panelArea) else { return }
        let policy = privacy.policy()
        guard policy.allowsPanel(on: key, frame: frame) else { return }
        keepSize = defaults.offscreenKeepSize
        let picker = OffscreenPanel(frame: frame, keepSize: keepSize)
        panel = picker
        picker.onDismiss = { [weak self] in self?.dismiss() }
        picker.onChoose = { [weak self, weak picker] item in
            guard let self, let picker, self.panel === picker else { return }
            self.choose(item, in: snapshot)
        }
        present(picker)
        guard panel === picker, picker.makeFirstResponder(picker.query),
              snapshot.panelArea.contains(picker.frame) else { dismiss(); return }
        guard snapshot.permits(policy) else {
            picker.unavailable("无法确认原屏幕。\n显示器或镜像限制生效时不查找。")
            return
        }
        guard hasAccess() else {
            picker.unavailable("需要辅助功能权限。\n请在系统设置中允许 DockEcho 后重试。")
            return
        }
        guard valid(snapshot) else { dismiss(); return }
        let apps = applications().filter { snapshot.permits(policy, app: $0.bundleID) }
        pending = apps.count
        if apps.isEmpty { picker.append([], finished: true); return }
        for app in apps { scan(app, in: snapshot, policy: policy, picker: picker) }
        DispatchQueue.main.asyncAfter(deadline: .now() + OffscreenDefaults.scanTimeout) { [weak self, weak picker] in
            guard let self, let picker, self.panel === picker, picker.loading else { return }
            self.reads.cancelAllOperations()
            picker.append(nil, finished: true)
        }
    }

    private func scan(_ app: WindowSearchApp, in snapshot: OffscreenArea,
                      policy: PreviewPrivacyPolicy, picker: OffscreenPanel) {
        let task = BlockOperation()
        task.addExecutionBlock { [weak self, weak picker, weak task, catalog, keepSize] in
            guard let task, !task.isCancelled else { return }
            let rows = catalog.read(app, in: snapshot, policy: policy, keepSize: keepSize) { task.isCancelled }
            guard !task.isCancelled else { return }
            DispatchQueue.main.async { [weak self, weak picker] in
                guard let self, let picker, self.panel === picker, picker.loading else { return }
                guard self.valid(snapshot, app: app), snapshot.panelArea.contains(picker.frame) else {
                    self.dismiss()
                    return
                }
                self.pending -= 1
                picker.append(catalog.access.current(app) ? rows : [], finished: self.pending == 0)
            }
        }
        reads.addOperation(task)
    }

    private func choose(_ item: OffscreenWindow, in snapshot: OffscreenArea) {
        clearList()
        busy = true
        let saved = generation
        WindowMover.queue.async { [weak self, access = catalog.access] in
            let result = item.recover(in: snapshot, using: access) {
                DispatchQueue.main.sync {
                    guard let self, self.generation == saved, self.idle() else { return false }
                    return self.valid(snapshot, app: item.window.owner) && access.current(item.window.owner)
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.busy = false
                guard self.generation == saved else { return }
                self.report(result, on: snapshot.destination.display.key)
            }
        }
    }

    private func report(_ result: OffscreenWindow.Result, on key: String) {
        guard available, let area = area(on: key), area.permits(privacy.policy()) else { return }
        let panel = MoveUndoPanel(recovery: result)
        guard panel.place(in: area.panelArea, nearBottom: true) else { return }
        notice = panel
        feedback(panel)
        DispatchQueue.main.asyncAfter(deadline: .now() + MoveUndoDefaults.feedbackTime) { [weak self, weak panel] in
            guard let self, self.notice === panel else { return }
            panel?.orderOut(nil)
            self.notice = nil
        }
    }
}
