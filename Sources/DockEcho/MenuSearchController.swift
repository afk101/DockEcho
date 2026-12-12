import AppKit
import Combine

/// One lookup for the status item and all copies. No background menu polling.
@MainActor
final class MenuSearchController: NSObject {
    private struct Selection {
        let item: DockItem
        let installation: ApplicationTarget
        let process: WindowSearchApp
        let display: CGDirectDisplayID
        let screenKey: String
    }

    private let defaults: UserDefaults
    private let privacy: PreviewPrivacy
    private let reads = OperationQueue()
    private var subscriptions = Set<AnyCancellable>()
    private var timeout: DispatchWorkItem?
    private(set) var panel: MenuSearchPanel?

    var workspace = NSWorkspace.shared.notificationCenter
    var frontmost: () -> WindowSearchApp? = { NSWorkspace.shared.frontmostApplication.flatMap(WindowSearchApp.eligible) }
    var owner = DragWindowCatalog.owner
    var current = WindowPinAccess().current
    var hasAccess: () -> Bool = { Permissions.accessibilityReported }
    var present: (MenuSearchPanel) -> Void = { $0.makeKeyAndOrderFront(nil) }
    var pasteboard: () -> NSPasteboard = { .general }
    var read: (WindowSearchApp, Operation) -> MenuSearchResult = { app, operation in
        MenuSearchCatalog(pid: app.pid) { operation.isCancelled || app.process?.isTerminated == true }.read()
    }

    init(defaults: UserDefaults, privacy: PreviewPrivacy) {
        self.defaults = defaults
        self.privacy = privacy
        super.init()
        reads.qualityOfService = .userInitiated
        reads.maxConcurrentOperationCount = 1
    }

    var available: Bool { defaults.menuSearchEnabled && !privacy.rules.blocksPreviews }

    /// Resolve the selected installation and process before tracking, then require
    /// both again on click. A relaunch, ambiguous instance or changed path is not a match.
    func add(to menu: NSMenu, for item: DockItem, on display: CGDirectDisplayID) {
        guard available, item.kind == .app, item.isRunning, let screen = ScreenGeometry.screen(withID: display),
              permits(item.id, screen), let installation = ApplicationTarget(item),
              let app = owner(item), app.bundleID == item.id, eligible(app) else { return }
        let row = menu.addItem(withTitle: MenuSearchDefaults.menuTitle, action: #selector(open(_:)), keyEquivalent: "")
        row.representedObject = Selection(item: item, installation: installation, process: app,
                                          display: display, screenKey: ScreenGeometry.displayKey(screen))
        row.target = self
        menu.addItem(.separator())
    }

    @objc private func open(_ sender: NSMenuItem) {
        dismiss()
        guard available, let selection = sender.representedObject as? Selection,
              let screen = ScreenGeometry.screen(withID: selection.display),
              ScreenGeometry.displayKey(screen) == selection.screenKey, permits(selection.item.id, screen),
              selection.installation == ApplicationTarget(selection.item),
              let app = owner(selection.item), app.pid == selection.process.pid,
              app.bundleID == selection.process.bundleID, app.process == selection.process.process else { return }
        show(app, on: screen)
    }

    func showFrontmost(on screen: NSScreen) {
        dismiss()
        // Resolve once before the panel borrows keyboard focus. Never follow a switch.
        guard available, let target = frontmost() else { return }
        show(target, on: screen)
    }

    private func eligible(_ app: WindowSearchApp) -> Bool {
        app.pid > 0 && app.pid != getpid() && !app.bundleID.isEmpty &&
            app.bundleID != MenuSearchDefaults.dockEcho && app.bundleID != Bundle.main.bundleIdentifier && current(app)
    }

    private func permits(_ id: String, _ screen: NSScreen, frame: NSRect? = nil) -> Bool {
        let policy = privacy.policy()
        // Menus are application-wide. Never inspect a window to guess the source
        // display. Fail closed if any connected display is protected or ambiguous.
        return policy.allowsPanel(on: ScreenGeometry.displayKey(screen), bundleID: id, frame: frame) &&
            Set(policy.displays.map(\.id)).count == policy.displays.count &&
            policy.displays.allSatisfy { policy.allowsPanel(on: $0.id) }
    }

    private func show(_ app: WindowSearchApp, on screen: NSScreen) {
        guard eligible(app), let frame = MenuSearchPanel.placement(in: screen.visibleFrame),
              permits(app.bundleID, screen, frame: frame) else { return }
        let authorized = hasAccess()
        let panel = MenuSearchPanel(frame: frame, application: app.name)
        self.panel = panel
        let valid = { [weak self, weak panel] () -> Bool in
            guard let self, let panel, self.panel === panel else { return false }
            guard self.available, self.eligible(app), self.hasAccess() == authorized,
                  self.permits(app.bundleID, screen, frame: panel.frame) else { self.dismiss(); return false }
            return true
        }
        panel.onDismiss = { [weak self] in self?.dismiss() }
        panel.copyShortcut = { [weak self] key in
            guard valid(), let board = self?.pasteboard() else { return false }
            board.clearContents()
            return board.setString(key, forType: .string)
        }
        observe(app, panel, valid)
        present(panel)
        guard valid() else { return }
        guard panel.makeFirstResponder(panel.query) else { return dismiss() }
        guard authorized else { return panel.display(.noAccess) }
        load(app, panel, valid)
    }

    private func observe(_ app: WindowSearchApp, _ panel: MenuSearchPanel, _ valid: @escaping () -> Bool) {
        privacy.invalidated.sink { [weak self] in self?.dismiss() }.store(in: &subscriptions)
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification, object: defaults)
            .sink { _ in _ = valid() }.store(in: &subscriptions)
        NotificationCenter.default.publisher(for: NSWindow.willCloseNotification, object: panel)
            .sink { [weak self] _ in self?.dismiss() }.store(in: &subscriptions)
        for event in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            workspace.publisher(for: event).sink { [weak self] _ in self?.dismiss() }.store(in: &subscriptions)
        }
        workspace.publisher(for: NSWorkspace.didTerminateApplicationNotification).sink { [weak self] note in
            guard let process = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  process.processIdentifier == app.pid else { return }
            self?.dismiss()
        }.store(in: &subscriptions)
        // AX trust has no change notification. Check it uncached, also before
        // delivery and copy. The timer never queries AX menus or window metadata.
        Timer.publish(every: PreviewSwitchConstants.sourceCheckInterval, on: .main, in: .common).autoconnect()
            .sink { _ in _ = valid() }.store(in: &subscriptions)
    }

    private func load(_ app: WindowSearchApp, _ panel: MenuSearchPanel, _ valid: @escaping () -> Bool) {
        let operation = BlockOperation()
        let expiry = DispatchWorkItem { [weak panel, weak operation] in
            guard valid(), let panel, panel.loading else { return }
            operation?.cancel()
            panel.display(.timedOut)
        }
        timeout = expiry
        DispatchQueue.main.asyncAfter(deadline: .now() + MenuSearchLimits.wait, execute: expiry)
        operation.addExecutionBlock { [weak self, weak operation, weak panel, read] in
            guard let operation, !operation.isCancelled else { return }
            let result = read(app, operation)
            guard !operation.isCancelled else { return }
            DispatchQueue.main.async { [weak self, weak panel] in
                guard !operation.isCancelled, valid() else { return }
                self?.timeout?.cancel()
                self?.timeout = nil
                panel?.display(result)
            }
        }
        reads.addOperation(operation)
    }

    func dismiss() {
        timeout?.cancel()
        timeout = nil
        subscriptions.removeAll()
        reads.cancelAllOperations()
        panel?.clear()
        panel = nil
    }
}
