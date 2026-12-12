import AppKit
import Combine

/// One in-memory list for the menu and every copy. Only the active panel does AX work.
@MainActor
final class WindowPinController {
    typealias Focus = @MainActor (WindowInfo, @escaping () -> Bool) -> Void
    private let defaults: UserDefaults
    private let privacy: PreviewPrivacy
    private let access: WindowPinAccess
    private let authorized: () -> Bool
    private let present: (WindowPinPanel) -> Void
    private let focus: Focus
    private let reads = OperationQueue()
    private var subscriptions = Set<AnyCancellable>()
    private var timer: AnyCancellable?
    private(set) var revision: UInt = 0
    private var fromCopy = false
    private var notice: String?
    private(set) var pins = WindowPins()
    private(set) var panel: WindowPinPanel?

    init(defaults: UserDefaults, privacy: PreviewPrivacy, access: WindowPinAccess = WindowPinAccess(),
         authorized: @escaping () -> Bool = { AXIsProcessTrusted() },
         present: @escaping @MainActor (WindowPinPanel) -> Void = { $0.makeKeyAndOrderFront(nil) },
         focus: @escaping Focus = { WindowActions.focus($0, allowed: $1) }) {
        self.defaults = defaults
        self.privacy = privacy
        self.access = access
        self.authorized = authorized
        self.present = present
        self.focus = focus
        reads.qualityOfService = .userInitiated
        reads.maxConcurrentOperationCount = 1
        privacy.invalidated.sink { [weak self] in self?.dismiss() }.store(in: &subscriptions)
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification, object: defaults)
            .sink { [weak self] _ in self?.settingsChanged() }.store(in: &subscriptions)
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.publisher(for: NSWorkspace.activeSpaceDidChangeNotification)
            .sink { [weak self] _ in self?.reset("已切换桌面，临时固定已清空") }.store(in: &subscriptions)
        workspace.publisher(for: NSWorkspace.didTerminateApplicationNotification)
            .sink { [weak self] note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                self?.terminated(app)
            }.store(in: &subscriptions)
    }

    var enabled: Bool { defaults.windowPinsEnabled }

    func existing(_ pin: WindowPin) -> WindowPin? { pins.entries.first { $0.matches(pin) } }

    func reset(_ reason: String? = nil) {
        dismiss()
        notice = pins.entries.isEmpty ? nil : reason
        pins = WindowPins()
    }

    func dismiss() {
        revision &+= 1
        timer = nil
        reads.cancelAllOperations()
        panel?.clear()
        panel = nil
    }

    private func settingsChanged() {
        if !enabled { reset() }
        else if fromCopy && !defaults.windowPinsOnCopies { dismiss() }
    }

    private func terminated(_ app: NSRunningApplication) {
        let expired = pins.entries.filter { $0.app.process == app }
        guard !expired.isEmpty || panel?.editing?.pin.app.process == app else { return }
        dismiss()
        for pin in expired { pins.remove(pin.id) }
        notice = "应用已退出，已移除对应窗口"
    }

    func remove(_ id: UUID) {
        dismiss()
        pins.remove(id)
    }

    func show(on screen: NSScreen, fromCopy: Bool = false, edit target: WindowPin? = nil) {
        dismiss()
        guard enabled, !privacy.presentationProtected, !fromCopy || defaults.windowPinsOnCopies,
              let frame = WindowPinPanel.placement(in: screen.visibleFrame, count: pins.entries.count,
                                                   editing: target != nil) else { return }
        self.fromCopy = fromCopy
        let panel = WindowPinPanel(frame: frame)
        self.panel = panel
        panel.onDismiss = { [weak self] in self?.dismiss() }
        present(panel)
        guard self.panel === panel else { return }
        let policy = privacy.policy()
        let context = WindowSearchContext(policy: policy, destination: ScreenGeometry.displayKey(screen), panel: panel.frame)
        // A blocked request may explain why, but must not render even a saved alias.
        guard !policy.rules.paused else { return panel.message("预览已暂停，恢复后可查看固定窗口") }
        guard Set(policy.displays.map(\.id)).count == policy.displays.count,
              policy.allowsPanel(on: context.destination, frame: panel.frame) else {
            return panel.message("此屏幕受预览隐私限制")
        }
        guard authorized() else { return panel.message("需要辅助功能权限才能确认窗口") }
        if let target {
            prepareEditor(existing(target) ?? target, panel, context)
        } else {
            loadList(panel, screen, context)
        }
    }

    private func loadList(_ panel: WindowPinPanel, _ screen: NSScreen, _ context: WindowSearchContext) {
        let entries = pins.entries
        panel.onEdit = { [weak self] row in
            guard let self else { return }
            self.show(on: screen, fromCopy: self.fromCopy, edit: row.pin)
        }
        panel.onRemove = { [weak self] row in
            guard let self else { return }
            self.remove(row.pin.id)
            self.show(on: screen, fromCopy: self.fromCopy)
        }
        panel.onOpen = { [weak self] row in self?.commit(row, in: context, alias: nil) }
        inspect(entries, context, label: true) { owner, panel, rows in
            let total = owner.pins.entries.count
            let unavailable = rows.count < total
            let hint = unavailable ? "部分窗口受限或不可用" : owner.notice
            owner.notice = nil
            panel.list(rows, total: total, hint: hint)
            owner.watch(rows, context)
        }
    }

    private func prepareEditor(_ pin: WindowPin, _ panel: WindowPinPanel, _ context: WindowSearchContext) {
        let editing = existing(pin) != nil
        // Reclaim confirmed closed windows before reporting a full list.
        let candidates = !editing && pins.full ? pins.entries + [pin] : [pin]
        panel.onSave = { [weak self] row, alias in self?.commit(row, in: context, alias: alias) }
        inspect(candidates, context) { owner, panel, rows in
            guard let row = rows.first(where: { $0.pin.id == pin.id }) else {
                return panel.message("窗口已关闭、受限或来源无法确认")
            }
            guard editing || !owner.pins.full else {
                return panel.message("已固定 \(WindowPinDefaults.capacity) 扇，请先取消一项")
            }
            panel.edit(row, existing: editing, total: owner.pins.entries.count)
            owner.watch([row], context)
        }
    }

    /// nil opens the selected window; an empty string explicitly follows its live title.
    private func commit(_ row: WindowPinRow, in context: WindowSearchContext, alias: String?) {
        guard let panel else { return }
        timer = nil
        reads.cancelAllOperations()
        revision &+= 1
        // Scrub the table/editor while the selected AX object is being checked again.
        panel.clear()
        let checking = WindowPinPanel(frame: context.panel)
        self.panel = checking
        checking.onDismiss = { [weak self] in self?.dismiss() }
        present(checking)
        inspect([row.pin], context) { owner, panel, verified in
            guard let fresh = verified.first, fresh.result.source == row.result.source else {
                return panel.message("窗口已关闭、受限或来源已变化")
            }
            owner.dismiss()
            if let alias {
                owner.pins.save(row.pin, alias: alias)
            } else {
                owner.activate(fresh, context)
            }
        }
    }

    private func activate(_ row: WindowPinRow, _ context: WindowSearchContext) {
        let request = revision
        focus(row.result.window) { [weak self] in
            guard let self, self.revision == request, self.valid(context),
                  self.existing(row.pin)?.id == row.pin.id,
                  case .available(let live) = self.access.inspect(row.pin, in: context) else { return false }
            return live.result.source == row.result.source && self.revision == request && self.valid(context)
        }
    }

    private func valid(_ context: WindowSearchContext) -> Bool {
        let policy = privacy.policy()
        return enabled && (!fromCopy || defaults.windowPinsOnCopies) && authorized() &&
            policy.rules == context.policy.rules && policy.displays == context.policy.displays &&
            policy.allowsPanel(on: context.destination, frame: panel?.frame ?? context.panel)
    }

    private func watch(_ rows: [WindowPinRow], _ context: WindowSearchContext) {
        guard !rows.isEmpty else { return }
        let interval = context.policy.rules.checkSources ? PreviewSwitchConstants.sourceCheckInterval : WindowPinDefaults.checkInterval
        let sources = rows.map(\.result.source)
        let targets = rows.map(\.pin)
        timer = Timer.publish(every: interval, on: .main, in: .common).autoconnect().sink { [weak self] _ in
            guard let self else { return }
            guard self.valid(context) else { self.dismiss(); return }
            guard self.reads.operationCount == 0 else { return }
            self.inspect(targets, context) { owner, _, latest in
                if latest.map(\.result.source) != sources {
                    owner.notice = "窗口已关闭或来源已变化"
                    owner.dismiss()
                }
            }
        }
    }

    /// A cancelled synchronous call may finish, but never repopulate a later session.
    private func inspect(_ targets: [WindowPin], _ context: WindowSearchContext, label: Bool = false,
                         receive: @escaping (WindowPinController, WindowPinPanel, [WindowPinRow]) -> Void) {
        guard valid(context) else { dismiss(); return }
        let request = revision
        let work = BlockOperation()
        work.addExecutionBlock { [weak self, weak work, access] in
            guard let work else { return }
            var checks = targets.map { pin in
                access.inspect(pin, in: context, label: label) { work.isCancelled }
            }
            // An earlier result can move while a later application answers very slowly.
            if label && targets.count > 1 && context.policy.rules.checkSources {
                for index in checks.indices {
                    guard !work.isCancelled else { return }
                    guard case .available(let row) = checks[index] else { continue }
                    if !access.sameSource(row, in: context) { checks[index] = .unavailable }
                }
            }
            guard !work.isCancelled else { return }
            DispatchQueue.main.async { [weak self, checks] in
                guard let self, self.revision == request, let panel = self.panel else { return }
                guard self.valid(context) else { self.dismiss(); return }
                var rows = [WindowPinRow]()
                for (pin, check) in zip(targets, checks) {
                    switch check {
                    case .available(let row) where access.current(pin.app): rows.append(row)
                    case .unavailable: break
                    default:
                        self.pins.remove(pin.id)
                        self.notice = "窗口已关闭，已取消固定"
                    }
                }
                receive(self, panel, rows)
            }
        }
        reads.addOperation(work)
    }
}
