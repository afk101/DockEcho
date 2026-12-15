import AppKit
import Combine

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private lazy var previews = PreviewController()
    private lazy var folderPreviews = FolderPreviewController(privacy: previews.privacy, trayStore: FileTray.sharedStore)
    private var assistant: PermissionsAssistant?
    private lazy var settings = DockEchoSettings(
        controller: DockController(realDock: realDock, privacy: previews.privacy),
        previews: previews.preferences, privacy: previews.privacy,
        folders: folderPreviews.preferences,
        permissions: PermissionStatus(privacy: previews.privacy),
        system: SystemSettingsGroups(login: LoginItemSettings(service: .system),
                                     updates: ReleaseSettings(), shortcuts: DockEchoShortcuts()),
        setMoveEnabled: { WindowMover.isEnabled = $0 }
    )
    private var controller: DockController { settings.controller }
    private lazy var settingsWindow = DockEchoSettingsWindow(settings: settings)
    private lazy var windowSearch = WindowSearchController(defaults: controller.defaults, privacy: settings.privacy) {
        [weak self] in self?.showAssistant(permissions: [.accessibility], welcome: false)
    }
    private lazy var menuSearch = MenuSearchController(defaults: controller.defaults, privacy: settings.privacy)
    private lazy var windowPins = WindowPinController(defaults: controller.defaults, privacy: settings.privacy)
    private lazy var offscreen = OffscreenController(defaults: controller.defaults, privacy: settings.privacy)
    private(set) lazy var focusedMove = FocusedWindowMoveController(defaults: controller.defaults, privacy: settings.privacy)
    private(set) lazy var adjacentFocus = AdjacentFocusController(defaults: controller.defaults, privacy: settings.privacy)
    private(set) lazy var sameScreenCycle = SameScreenCycleController(defaults: controller.defaults, privacy: settings.privacy)
    private lazy var moveUndo = MoveUndo(defaults: controller.defaults, privacy: settings.privacy)
    private let presentMoveNotice: (MoveUndoPanel) -> Void
    private var moveNotice: MoveUndoPanel?
    private var undoItem: NSMenuItem?
    private let idleSleep: IdleSleepSession
    private var idleSleepItem: NSMenuItem?
    private var permissionObservation: AnyCancellable?
    private let notifications: NotificationCenter
    private var commandsStarted = false
    private let realDock = RealDockWatcher()
    private let fitter = WindowFitter()
    private var statusItem: NSStatusItem!

    // Main menu
    private let mainMenu = NSMenu()
    private let copyStatusItem = NSMenuItem(title: CopyStatus.menuTitle, action: nil, keyEquivalent: "")
    private let presentationItem = NSMenuItem(title: PreviewPrivacyKeys.presentationTitle, action: nil, keyEquivalent: "")
    private var presentationObservation: AnyCancellable?
    private weak var trackingMenu: NSMenu?
    private var diagnosticsItem: NSMenuItem?
    private let runningMenu = NSMenu(title: DisplayPreferenceConstants.runningMenuTitle)
    var runningCommands = RunningAppCommand.current
    private let primaryItem = NSMenuItem(title: GeneralPreference.includePrimaryScreen.title, action: nil, keyEquivalent: "")
    private let previewsItem = NSMenuItem(title: GeneralPreference.showWindowPreviews.title, action: nil, keyEquivalent: "")
    private let displayItem = NSMenuItem(title: GeneralPreference.openOnClickedDisplay.title, action: nil, keyEquivalent: "")
    private let fitItem = NSMenuItem(title: GeneralPreference.keepWindowsClearOfDock.title, action: nil, keyEquivalent: "")
    private weak var recordingRequestItem: NSMenuItem?
    private let accessItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private var permissionRows = [(permission: AssistantPermission, status: NSMenuItem)]()

    private let trayItem = NSMenuItem(title: FileTrayConstants.menuTitle, action: nil, keyEquivalent: "")
    private let pinsItem = NSMenuItem(title: WindowPinDefaults.menuTitle, action: nil, keyEquivalent: "")
    private let menuSearchItem = NSMenuItem(title: MenuSearchDefaults.menuTitle, action: nil, keyEquivalent: "")
    private let offscreenItem = NSMenuItem(title: OffscreenDefaults.menuTitle, action: nil, keyEquivalent: "")
    private let searchItem = NSMenuItem(title: WindowSearchDefaults.menuTitle, action: nil, keyEquivalent: "")
    private let groupsItem = NSMenuItem(title: LaunchGroupDefaults.menuTitle, action: nil, keyEquivalent: "")
    private let toolsItem = NSMenuItem(title: ToolLayout.menuTitle, action: nil, keyEquivalent: "")

    init(settings: DockEchoSettings? = nil, notifications: NotificationCenter = .default,
         windowSearch: WindowSearchController? = nil, menuSearch: MenuSearchController? = nil,
         windowPins: WindowPinController? = nil,
         offscreen: OffscreenController? = nil, moveUndo: MoveUndo? = nil,
         idleSleep: IdleSleepSession? = nil,
         presentMoveNotice: @escaping @MainActor (MoveUndoPanel) -> Void = { $0.orderFrontRegardless() },
         permissionState: (() -> (Bool, Bool))? = nil) {
        self.idleSleep = idleSleep ?? IdleSleepSession()
        self.presentMoveNotice = presentMoveNotice
        self.notifications = notifications
        super.init()
        if let settings { self.settings = settings }
        if let permissionState {
            self.settings.permissions = PermissionStatus(privacy: self.settings.privacy, reports: { includeScreen in
                let (ax, recording) = permissionState()
                return (ax, includeScreen ? recording : nil)
            }, probe: { $0(nil) }, actions: self.settings.permissions.actions)
        }
        if let windowSearch { self.windowSearch = windowSearch }
        if let menuSearch { self.menuSearch = menuSearch }
        if let windowPins { self.windowPins = windowPins }
        if let offscreen { self.offscreen = offscreen }
        if let moveUndo { self.moveUndo = moveUndo }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !commandsStarted else { return }
        NSApp.applicationIconImage = Logo.image(size: 512)

        previews.windowPins = windowPins
        previews.onThumbnailSuccess = { [weak self] in self?.settings.permissions.thumbnailSucceeded() }
        controller.previews = previews
        controller.folderPreviews = folderPreviews
        controller.onHover = { [weak self] hover in self?.routeHover(hover) }
        controller.onDismissPreviews = { [weak self] in
            self?.previews.hideNow()
            self?.folderPreviews.hideNow()
        }

        realDock.onHover = { [weak self] hover in self?.controller.routeHover(hover) }
        realDock.start(trackingBounds: controller.includePrimaryScreen)      // first, so the copies know which display already shows the real Dock
        realDock.onDockDisplayChange = { [weak self] in self?.controller.reconcileWindows() }
        realDock.onDockBoundsChange = { [weak self] in self?.controller.dockBoundsChanged() }
        controller.start()
        fitter.reservations = { [weak self] in self?.controller.reservations() ?? [] }
        previews.windowPairs.reservations = { [weak self] in
            guard let self, GeneralPreference.keepWindowsClearOfDock.value(in: self.controller.defaults),
                  !self.controller.copiesHidden else { return [] }
            return self.controller.reservations()
        }
        offscreen.reservations = previews.windowPairs.reservations
        previews.tileUndo.reservations = previews.windowPairs.reservations
        focusedMove.reservations = previews.windowPairs.reservations
        fitter.start()
        // Missing permissions are explained in a window rather than with bare system prompts.
        let missing = PermissionsAssistant.missingAtLaunch(status: settings.permissions, defaults: controller.defaults)
        if !missing.isEmpty { showAssistant(permissions: missing) }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.menu = startCommands()
    }

    // Only copies emit .folder. Both presenters must see a switch even if one is disabled.
    private func routeHover(_ hover: DockHover) {
        previews.routeHover(hover, folders: folderPreviews)
    }

    // MARK: Menu

    /// Register receivers before the first saved key can fire. Reusing the settings
    /// window never adds observers or creates another menu.
    func startCommands() -> NSMenu {
        guard !commandsStarted else { return mainMenu }
        commandsStarted = true
        notifications.addObserver(self, selector: #selector(toggleCopies),
                                  name: .dockEchoToggleCopiesRequested, object: nil)
        notifications.addObserver(self, selector: #selector(enablePresentation(_:)),
                                  name: .dockEchoEnablePresentationRequested, object: nil)
        notifications.addObserver(self, selector: #selector(openTrayOnPointerDisplay(_:)),
                                  name: .dockEchoOpenFileTrayRequested, object: nil)
        notifications.addObserver(self, selector: #selector(openWindowPanelOnPointerDisplay(_:)),
                                  name: .dockEchoOpenWindowSearchRequested, object: nil)
        notifications.addObserver(self, selector: #selector(openWindowPanelOnPointerDisplay(_:)),
                                  name: .dockEchoOpenWindowPinsRequested, object: nil)
        notifications.addObserver(self, selector: #selector(openWindowPanelOnPointerDisplay(_:)),
                                  name: .dockEchoOpenToolsRequested, object: nil)
        notifications.addObserver(self, selector: #selector(moveFocusedWindow(_:)),
                                  name: .dockEchoMoveFocusedWindowRequested, object: nil)
        notifications.addObserver(self, selector: #selector(cycleSameScreen(_:)),
                                  name: .dockEchoCycleSameScreenRequested, object: nil)
        notifications.addObserver(self, selector: #selector(focusAdjacent(_:)),
                                  name: .dockEchoAdjacentFocusRequested, object: nil)
        notifications.addObserver(self, selector: #selector(previousWindow(_:)),
                                  name: .dockEchoPreviousWindowRequested, object: nil)
        notifications.addObserver(self, selector: #selector(activatePinOnPointerDisplay(_:)),
                                  name: .dockEchoActivatePinRequested, object: nil)
        notifications.addObserver(self, selector: #selector(browseCopy(_:)),
                                  name: .dockEchoBrowseCopyRequested, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(refreshCommands),
                                               name: UserDefaults.didChangeNotification, object: controller.defaults)
        NotificationCenter.default.addObserver(self, selector: #selector(menuTracking(_:)),
                                               name: NSMenu.didBeginTrackingNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(menuTracking(_:)),
                                               name: NSMenu.didEndTrackingNotification, object: nil)
        presentationObservation = settings.privacy.presentationChanged.sink { [weak self] protected in
            if protected { self?.dismissTransientUI() }
            self?.refreshCommands()
        }
        settings.system.shortcuts.onBrowseInvalidated = { [weak self] in self?.controller.panels.browser?.dismiss() }
        settings.system.shortcuts.onPreviousWindowChange = { [weak self] enabled in
            self?.controller.previews?.windowReturn.enabled = enabled
        }
        settings.system.shortcuts.start(pinSets: controller.panels.pinSets)

        mainMenu.delegate = self
        add(mainMenu, "About DockEcho…", #selector(showAbout))
        mainMenu.addItem(.separator())
        configure(presentationItem, #selector(togglePresentation))
        mainMenu.addItem(presentationItem)
        add(mainMenu, SettingsWindowText.title + "…", #selector(showDockEchoSettings))
        controller.panels.showCopySettings = { [weak self] key in self?.settingsWindow.show(copyDisplay: key) }
        configure(copyStatusItem, #selector(showCopyStatus))
        updateCopyStatusItem()
        mainMenu.addItem(copyStatusItem)
        configure(searchItem, #selector(searchWindows))
        mainMenu.addItem(searchItem)
        configure(offscreenItem, #selector(recoverOffscreenWindow))
        mainMenu.addItem(offscreenItem)
        controller.panels.menuSearch = menuSearch
        configure(menuSearchItem, #selector(searchMenus))
        mainMenu.addItem(menuSearchItem)
        controller.panels.windowPins = windowPins
        configure(pinsItem, #selector(openWindowPins))
        mainMenu.addItem(pinsItem)
        let running = NSMenuItem(title: runningMenu.title, action: nil, keyEquivalent: "")
        runningMenu.delegate = self
        // Keep a keyboard-navigable submenu even before its first opening.
        runningMenu.addItem(withTitle: "正在读取…", action: nil, keyEquivalent: "").isEnabled = false
        running.submenu = runningMenu
        mainMenu.addItem(running)
        controller.panels.pinSetMenu.add(to: mainMenu, persistent: true)
        MoveUndo.current = moveUndo
        moveUndo.changed = { [weak self] notice, key in self?.updateMoveNotice(notice, on: key) }
        configure(groupsItem, #selector(openGroups))
        mainMenu.addItem(groupsItem)
        configure(trayItem, #selector(openTray))
        mainMenu.addItem(trayItem)
        configure(toolsItem, #selector(openTools))
        mainMenu.addItem(toolsItem)
        idleSleep.didExpire = { [weak self] in self?.refreshIdleSleep() }
        mainMenu.addItem(.separator())
        add(mainMenu, "Dock Settings…", #selector(openDockSettings), key: ",")
        add(mainMenu, "Refresh Dock", #selector(refresh), key: "r")
        configure(primaryItem, #selector(togglePrimary))
        mainMenu.addItem(primaryItem)
        configure(displayItem, #selector(toggleDisplay))
        displayItem.toolTip = "When an app has no window on the display you click, move its window there "
            + "(requires the \(Permissions.accessibilityName) permission)."
        mainMenu.addItem(displayItem)
        configure(fitItem, #selector(toggleFit))
        fitItem.toolTip = "On displays with a copy, shorten filled, zoomed or tiled windows so they stop "
            + "above it, as macOS does for the real Dock (requires the \(Permissions.accessibilityName) permission)."
        mainMenu.addItem(fitItem)
        // Shown only when a feature that needs Accessibility is on but the permission is missing
        // (or was invalidated, e.g. by an ad-hoc re-signature).
        configure(accessItem, #selector(showPermissionsAssistant))
        accessItem.indentationLevel = 1
        accessItem.isHidden = true
        mainMenu.addItem(accessItem)
        mainMenu.addItem(.separator())

        configure(previewsItem, #selector(togglePreviews))
        mainMenu.addItem(previewsItem)

        let permissionsMenu = NSMenu(title: "Permissions")
        add(permissionsMenu, "Permissions Assistant…", #selector(showPermissionsAssistant))
        add(permissionsMenu, PermissionStatusText.recheck, #selector(recheckPermissions))
        for permission in AssistantPermission.allCases {
            permissionsMenu.addItem(.separator())
            let status = add(permissionsMenu, "", #selector(showPermissionDetails(_:)))
            status.representedObject = permission
            status.toolTip = "查看\(permission.name)说明"
            permissionRows.append((permission, status))
            let action = permission == .accessibility ? #selector(openAccessibility) : #selector(openScreenRecording)
            let request = add(permissionsMenu, "申请\(permission.name)…", action)
            request.toolTip = permission.sectionName
            if permission == .screenRecording { recordingRequestItem = request }
        }
        let permissionsRoot = NSMenuItem(title: permissionsMenu.title, action: nil, keyEquivalent: "")
        permissionsRoot.submenu = permissionsMenu
        mainMenu.addItem(permissionsRoot)
        permissionObservation = settings.permissions.$snapshot.sink { [weak self] in self?.showPermissionStatus($0) }

        mainMenu.addItem(.separator())
        diagnosticsItem = add(mainMenu, "Copy Diagnostics", #selector(copyDiagnostics))
        add(mainMenu, "Quit DockEcho", #selector(quit), key: "q")
        refreshCommands()
        return mainMenu
    }

    func applicationWillTerminate(_ notification: Notification) {
        guard commandsStarted else { return }
        idleSleep.didExpire = nil
        idleSleep.stop()
        settings.system.shortcuts.stop()
        settings.system.shortcuts.onBrowseInvalidated = nil
        settings.system.shortcuts.onPreviousWindowChange = nil
        presentationObservation = nil
        NotificationCenter.default.removeObserver(self, name: NSMenu.didBeginTrackingNotification, object: nil)
        NotificationCenter.default.removeObserver(self, name: NSMenu.didEndTrackingNotification, object: nil)
        if !controller.defaults.presentationProtected { controller.panels.launchPanel.close() }
        controller.panels.tools.close()
        offscreen.dismiss()
        adjacentFocus.dismiss()
        windowSearch.dismiss()
        menuSearch.dismiss()
        controller.panels.menuSearch = nil
        controller.panels.showCopySettings = nil
        windowPins.reset()
        controller.panels.windowPins = nil
        previews.hideNow()
        previews.tileUndo.reset()
        moveUndo.reset()
        moveUndo.changed = nil
        if MoveUndo.current === moveUndo { MoveUndo.current = nil }
        notifications.removeObserver(self, name: .dockEchoToggleCopiesRequested, object: nil)
        notifications.removeObserver(self, name: .dockEchoEnablePresentationRequested, object: nil)
        notifications.removeObserver(self, name: .dockEchoOpenFileTrayRequested, object: nil)
        notifications.removeObserver(self, name: .dockEchoOpenWindowSearchRequested, object: nil)
        notifications.removeObserver(self, name: .dockEchoOpenWindowPinsRequested, object: nil)
        notifications.removeObserver(self, name: .dockEchoOpenToolsRequested, object: nil)
        notifications.removeObserver(self, name: .dockEchoMoveFocusedWindowRequested, object: nil)
        notifications.removeObserver(self, name: .dockEchoCycleSameScreenRequested, object: nil)
        notifications.removeObserver(self, name: .dockEchoAdjacentFocusRequested, object: nil)
        notifications.removeObserver(self, name: .dockEchoPreviousWindowRequested, object: nil)
        notifications.removeObserver(self, name: .dockEchoActivatePinRequested, object: nil)
        notifications.removeObserver(self, name: .dockEchoBrowseCopyRequested, object: nil)
        NotificationCenter.default.removeObserver(self, name: UserDefaults.didChangeNotification, object: controller.defaults)
        runningMenu.removeAllItems()
        // A retained menu must release the reusable command rows before the next startCommands.
        permissionObservation = nil
        permissionRows.first?.status.menu?.removeAllItems()
        permissionRows.removeAll()
        controller.panels.pinSetMenu.retireStatusItem()
        mainMenu.removeAllItems()
        idleSleepItem = nil
        commandsStarted = false
    }

    @discardableResult
    private func add(_ menu: NSMenu, _ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    private func configure(_ item: NSMenuItem, _ action: Selector) {
        item.action = action
        item.target = self
    }

    @objc private func menuTracking(_ note: Notification) {
        guard let menu = note.object as? NSMenu else { return }
        if note.name == NSMenu.didBeginTrackingNotification {
            // AppKit 可以先通知开始跟踪，再调用 menuNeedsUpdate。
            if menu === mainMenu { updateCopyStatusItem() }
            trackingMenu = menu
        } else if trackingMenu === menu { trackingMenu = nil }
    }

    // 打开时取快照。跟踪期间副本可能因指针离开边缘而收起，不移动菜单项。
    private func updateCopyStatusItem() {
        guard trackingMenu == nil else { return }
        copyStatusItem.isHidden = controller.hasVisibleCopies
    }

    /// Includes the native group picker, file importers and path-bearing errors.
    /// NSApp only owns DockEcho windows. Do not touch another process or return a selection.
    private func dismissTransientUI() {
        trackingMenu?.cancelTrackingWithoutAnimation()
        let modal = NSApp.modalWindow
        for panel in NSApp.windows.compactMap({ $0 as? NSOpenPanel }) where panel.isVisible {
            panel.cancel(nil)
        }
        if let modal, !(modal is NSOpenPanel), modal === NSApp.modalWindow {
            NSApp.abortModal()
            modal.orderOut(nil)
        }
    }

    @objc private func refreshCommands() {
        let defaults = controller.defaults
        let protected = defaults.presentationProtected
        presentationItem.state = protected ? .on : .off
        statusItem?.button?.image = NSImage(systemSymbolName: protected ? "shield.fill" : "dock.rectangle",
                                           accessibilityDescription: protected ? "DockEcho，演示保护已开启" : "DockEcho")
        primaryItem.state = controller.includePrimaryScreen ? .on : .off
        previewsItem.state = settings.previews.enabled ? .on : .off
        displayItem.state = GeneralPreference.openOnClickedDisplay.value(in: defaults) ? .on : .off
        fitItem.state = GeneralPreference.keepWindowsClearOfDock.value(in: defaults) ? .on : .off
        controller.refreshAccessoryItems()
        pinsItem.isHidden = protected || !defaults.windowPinsEnabled
        settings.system.shortcuts.refreshAvailability()
        offscreen.settingsChanged()
        offscreenItem.isHidden = !offscreen.available
        windowSearch.settingsChanged()
        menuSearchItem.isHidden = !menuSearch.available
        searchItem.isHidden = !defaults.windowSearchEnabled || settings.privacy.rules.blocksPreviews
        trayItem.isHidden = !defaults.fileTrayAvailable
        groupsItem.isHidden = !defaults.launchGroupsAvailable
        toolsItem.isHidden = !controller.panels.tools.isEnabled
        diagnosticsItem?.isHidden = protected
        refreshIdleSleep()
    }

    /// Refreshes checkmarks every time the menu opens.
    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === runningMenu { return refreshRunningApps() }
        guard menu === mainMenu else { return }
        moveUndo.settingsChanged()
        refreshCommands()
        updateCopyStatusItem()
        settings.permissions.refresh()
        // Avoid moving the main menu's action targets when a late AX reply arrives.
        let snapshot = settings.permissions.snapshot
        accessItem.title = "检查辅助功能权限…"
        let needsAttention = snapshot.accessibility == false || snapshot.dockRead == .unavailable
        accessItem.isHidden = !needsAttention || [displayItem, fitItem, previewsItem].allSatisfy { $0.state == .off }
    }

    private func showPermissionStatus(_ snapshot: PermissionSnapshot) {
        recordingRequestItem?.isHidden = snapshot.noScreenCapture
        for (permission, item) in permissionRows {
            let title = "\(permission.name) · \(snapshot.report(permission)) · \(snapshot.result(permission))"
            let detail = snapshot.guidance(permission)
            let label = NSMutableAttributedString(string: title, attributes: [.font: NSFont.menuFont(ofSize: 0)])
            label.append(NSAttributedString(string: "\n" + detail, attributes: [
                .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                .foregroundColor: NSColor.secondaryLabelColor
            ]))
            item.title = title
            item.attributedTitle = label
            item.setAccessibilityLabel(title + "，" + detail)
            item.state = snapshot.confirmed(permission) ? .on : .off
        }
    }

    @objc private func showPermissionDetails(_ sender: NSMenuItem) {
        guard let permission = sender.representedObject as? AssistantPermission else { return }
        showAssistant(permissions: [permission], welcome: false)
    }

    @objc private func recheckPermissions() { settings.permissions.refresh(recheck: true) }

    private func refreshIdleSleep() {
        let defaults = controller.defaults
        let enabled = defaults.idleSleepMenuEnabled
        guard enabled || idleSleepItem != nil || idleSleep.state != .idle else { return }
        if !enabled {
            idleSleep.stop()
        } else if case .active(let end) = idleSleep.state, end <= Date() {
            // A menu can open after wake before the main run loop fires the timer.
            idleSleep.stop()
        }
        let title: String
        var checked = false
        switch idleSleep.state {
        case .idle:
            title = "\(IdleSleepDefaults.title) \(defaults.idleSleepMinutes) 分钟"
        case .active(let end):
            let clock = DateFormatter.localizedString(from: end, dateStyle: .none, timeStyle: .short)
            let day = Calendar.current.isDateInTomorrow(end) ? "明天 " : ""
            title = "保持唤醒至 \(day)\(clock) · 立即结束"
            checked = true
        case .startFailed:
            title = "未能保持唤醒 · 重试 \(defaults.idleSleepMinutes) 分钟"
        case .stopFailed:
            title = "未能确认唤醒已结束 · 重试结束"
        }

        // Never reinterpret a pending End click as Start when the session expires.
        if let old = idleSleepItem {
            if enabled && old.title == title { return }
            if mainMenu.highlightedItem === old { mainMenu.cancelTrackingWithoutAnimation() }
            mainMenu.removeItem(old)
            idleSleepItem = nil
        }
        guard enabled, toolsItem.menu === mainMenu else { return }
        let item = NSMenuItem(title: title, action: #selector(changeIdleSleep(_:)), keyEquivalent: "")
        item.target = self
        item.state = checked ? .on : .off
        item.setAccessibilityLabel(title)
        mainMenu.insertItem(item, at: mainMenu.index(of: toolsItem) + 1)
        idleSleepItem = item
    }

    @objc private func changeIdleSleep(_ sender: NSMenuItem) {
        guard commandsStarted, sender === idleSleepItem, controller.defaults.idleSleepMenuEnabled else { return }
        switch idleSleep.state {
        case .idle, .startFailed: idleSleep.start(minutes: controller.defaults.idleSleepMinutes)
        case .active, .stopFailed: idleSleep.stop()
        }
        refreshIdleSleep()
    }

    // Each menu item and button belongs to one ticket, even if a second move completes
    // while the original menu is tracking. No global shortcut or key window is needed.
    private func updateMoveNotice(_ notice: MoveUndo.Notice?, on key: String?) {
        moveNotice?.orderOut(nil)
        moveNotice = nil
        if let undoItem { mainMenu.removeItem(undoItem); self.undoItem = nil }
        guard let notice, let key, let visible = moveUndo.panelArea(for: key) else { return }
        if case .available(let number) = notice {
            let item = NSMenuItem(title: MoveNoticeLayout.menuTitle, action: #selector(undoMove(_:)),
                                  keyEquivalent: MoveNoticeLayout.menuKey)
            item.keyEquivalentModifierMask = [.command, .option]
            item.representedObject = number
            item.target = self
            mainMenu.insertItem(item, at: mainMenu.index(of: searchItem))
            undoItem = item
        }
        let panel = MoveUndoPanel(notice: notice) { [weak self] in self?.moveUndo.undo($0) }
        guard panel.place(in: visible), settings.privacy.policy().allowsPanel(on: key, frame: panel.frame) else { return }
        moveNotice = panel
        presentMoveNotice(panel)
    }

    @objc private func undoMove(_ item: NSMenuItem) {
        guard item === undoItem, let number = item.representedObject as? UInt64 else { return }
        moveUndo.undo(number)
    }

    // Read the live process list only when this submenu opens, never the filtered shelf.
    private func refreshRunningApps() {
        runningMenu.removeAllItems()
        let commands = runningCommands().sorted {
            $0.name == $1.name ? $0.pid < $1.pid : $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        let names = Dictionary(grouping: commands, by: \.name)
        for command in commands {
            let title = names[command.name]?.count == 1 ? command.name : "\(command.name)（\(command.pid)）"
            let row = add(runningMenu, title, #selector(openRunningApp(_:)))
            row.setAccessibilityLabel(title)
            row.representedObject = command
            row.image = command.icon
        }
        if commands.isEmpty {
            runningMenu.addItem(withTitle: "暂无运行应用", action: nil, keyEquivalent: "").isEnabled = false
        }
    }

    @objc private func openRunningApp(_ sender: NSMenuItem) {
        guard sender.menu === runningMenu, let command = sender.representedObject as? RunningAppCommand else { return }
        command.open()
    }

    // MARK: Actions

    @objc private func showDockEchoSettings() { settingsWindow.show() }

    @objc private func showCopyStatus() { settingsWindow.showCopyStatus() }

    @objc private func togglePresentation() { settings.privacy.presentationProtected.toggle() }

    @objc private func enablePresentation(_ note: Notification) {
        guard commandsStarted, let registration = note.object as? UUID,
              settings.system.shortcuts.isCurrent(registration, for: .enablePresentationProtection),
              !settings.privacy.presentationProtected else { return }
        settings.privacy.presentationProtected = true
    }

    @objc private func togglePrimary() { controller.includePrimaryScreen.toggle() }
    @objc private func togglePreviews() { settings.previews.enabled.toggle() }
    @objc private func toggleDisplay() {
        settings.setMoveEnabled(!GeneralPreference.openOnClickedDisplay.value(in: controller.defaults))
    }
    @objc private func toggleFit() {
        let preference = GeneralPreference.keepWindowsClearOfDock
        controller.defaults.set(!preference.value(in: controller.defaults), forKey: preference.key)
    }

    @objc private func toggleCopies() { controller.copiesHidden.toggle() }

    @objc private func openWindowPins() {
        guard commandsStarted, !controller.defaults.presentationProtected,
              let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
        else { return }
        windowPins.show(on: screen)
    }

    @objc private func searchMenus() {
        guard commandsStarted, menuSearch.available,
              let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) else { return }
        menuSearch.showFrontmost(on: screen)
    }

    @objc private func recoverOffscreenWindow() {
        guard commandsStarted else { return }
        offscreen.show()
    }

    @objc private func searchWindows() {
        guard commandsStarted, !controller.defaults.presentationProtected,
              let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
        else { return }
        windowSearch.show(on: screen)
    }

    @objc private func openWindowPanelOnPointerDisplay(_ note: Notification) {
        guard commandsStarted, !controller.defaults.presentationProtected,
              let id = note.userInfo?[ShortcutConstants.displayIDKey] as? CGDirectDisplayID,
              let screen = ScreenGeometry.screen(withID: id) else { return }
        switch note.name {
        case .dockEchoOpenWindowSearchRequested: windowSearch.show(on: screen)
        case .dockEchoOpenWindowPinsRequested: windowPins.show(on: screen)
        case .dockEchoOpenToolsRequested: controller.panels.tools.showFromShortcut(on: screen)
        default: break
        }
    }

    @objc private func moveFocusedWindow(_ note: Notification) {
        guard commandsStarted, let registration = note.object as? UUID else { return }
        // 方向只由仍生效的注册令牌确定，排队后也必须是同一个动作。
        let direction = WindowMoveDirection.allCases.first {
            settings.system.shortcuts.isCurrent(registration, for: $0.action)
        }
        let action = direction?.action ?? .moveFocusedWindow
        let pointer = note.userInfo?[ShortcutConstants.displayIDKey] as? CGDirectDisplayID
        focusedMove.move(pointer: pointer, direction: direction) { [weak self] in
            self?.settings.system.shortcuts.isCurrent(registration, for: action) == true
        }
    }

    @objc private func cycleSameScreen(_ note: Notification) {
        guard commandsStarted, trackingMenu == nil, NSApp.modalWindow == nil,
              let registration = note.object as? UUID else { return }
        sameScreenCycle.cycle { [weak self] in
            self?.settings.system.shortcuts.isCurrent(registration, for: .cycleSameScreen) == true
        }
    }

    @objc private func focusAdjacent(_ note: Notification) {
        guard commandsStarted, trackingMenu == nil, NSApp.modalWindow == nil,
              let registration = note.object as? UUID,
              let direction = WindowMoveDirection.allCases.first(where: {
                  settings.system.shortcuts.isCurrent(registration, for: $0.focusAction)
              }) else { return }
        adjacentFocus.focus(direction) { [weak self] in
            guard let self, self.commandsStarted, self.trackingMenu == nil, NSApp.modalWindow == nil else { return false }
            return self.settings.system.shortcuts.isCurrent(registration, for: direction.focusAction)
        }
    }

    @objc private func previousWindow(_ note: Notification) {
        guard commandsStarted, trackingMenu == nil, NSApp.modalWindow == nil,
              let registration = note.object as? UUID,
              settings.system.shortcuts.isCurrent(registration, for: .previousWindow) else { return }
        controller.previews?.windowReturn.press()
    }

    @objc private func browseCopy(_ note: Notification) {
        guard commandsStarted, trackingMenu == nil, NSApp.modalWindow == nil,
              let registration = note.object as? UUID,
              let id = note.userInfo?[ShortcutConstants.displayIDKey] as? CGDirectDisplayID else { return }
        controller.browseCopy(on: id) { [weak self] in
            self?.settings.system.shortcuts.isCurrent(registration, for: .browseCopy) == true
        }
    }

    @objc private func activatePinOnPointerDisplay(_ note: Notification) {
        guard commandsStarted, let id = note.userInfo?[ShortcutConstants.displayIDKey] as? CGDirectDisplayID,
              let index = note.userInfo?[ShortcutConstants.pinIndexKey] as? Int else { return }
        controller.activatePin(at: index, on: id)
    }

    @objc private func openTrayOnPointerDisplay(_ note: Notification) {
        guard controller.defaults.fileTrayAvailable,
              let id = note.userInfo?[ShortcutConstants.displayIDKey] as? CGDirectDisplayID,
              let screen = ScreenGeometry.screen(withID: id) else { return }
        controller.panels.fileTray.show(on: screen)
    }

    @objc private func openTray() {
        guard controller.defaults.fileTrayAvailable else { return }
        controller.panels.fileTray.show(on: NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) })
    }

    @objc private func openTools() { controller.panels.tools.show() }

    @objc private func openGroups() {
        guard controller.defaults.launchGroupsAvailable else { return }
        controller.panels.launchPanel.show()
    }

    @objc private func showPermissionsAssistant() { showAssistant(permissions: AssistantPermission.allCases) }

    private func showAssistant(permissions: [AssistantPermission], welcome: Bool = true) {
        if assistant == nil {
            assistant = PermissionsAssistant(status: settings.permissions, defaults: controller.defaults)
            assistant?.onClose = { [weak self] in self?.assistant = nil }
        }
        assistant?.show(permissions: permissions, welcome: welcome)
    }

    @objc private func openAccessibility() {
        let status = settings.permissions
        // Keep the explicit request's existing runtime check out of the status display.
        let available = controller.defaults.presentationProtected
            ? status.snapshot.accessibility == true : status.actions.accessibilityAvailable()
        if !available { status.actions.requestAccessibility() }
        status.actions.open(.accessibility)
    }

    @objc private func openScreenRecording() {
        // The system prompt only appears once; after that, the settings pane is the way.
        settings.permissions.requestRecording(fromAssistant: false)
    }

    /// Copies a description of the displays and copies, to help diagnose display problems.
    @objc private func copyDiagnostics() {
        // Display names are also hidden in Settings. Do not read or paste them during a presentation.
        guard !controller.defaults.presentationProtected else { return }
        var lines = ["DockEcho \(DockEchoRelease.currentVersion) on macOS \(ProcessInfo.processInfo.operatingSystemVersionString)"]
        if !controller.hasScopedFolders {
            for (i, s) in NSScreen.screens.enumerated() {
                lines.append("Display \(i): id \(ScreenGeometry.displayID(s)), \"\(s.localizedName)\", "
                             + "frame \(s.frame), scale \(s.backingScaleFactor)")
            }
            lines.append("Real Dock display: \(realDock.dockDisplay.map { "\($0)" } ?? "unknown")")
        }
        lines.append("Also show on the real Dock's display: \(controller.includePrimaryScreen)")
        lines += controller.diagnostics()
        lines += Permissions.diagnostics(in: controller.defaults)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
    }

    @objc private func showAbout() {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let credits = NSAttributedString(
            string: "Imagined by Daniel Glazman, created by Anthropic Claude",
            attributes: [.font: NSFont.systemFont(ofSize: 12),
                         .foregroundColor: NSColor.secondaryLabelColor,
                         .paragraphStyle: style])

        // The app is an accessory (no Dock icon): bring it forward so the panel is visible.
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "DockEcho",
            .applicationIcon: Logo.image(size: 256),
            .applicationVersion: DockEchoRelease.currentVersion,
            .credits: credits,
            NSApplication.AboutPanelOptionKey(rawValue: "Copyright"): "Free and open source"
        ])
    }

    /// Opens System Settings > Desktop & Dock (System Preferences pane on macOS 12).
    @objc private func openDockSettings() {
        if #available(macOS 13.0, *),
           let url = URL(string: "x-apple.systempreferences:com.apple.Desktop-Settings.extension"),
           NSWorkspace.shared.open(url) {
            return
        }
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Library/PreferencePanes/Dock.prefPane"))
    }

    @objc private func refresh() { controller.rebuildWindows() }
    @objc private func quit() { NSApp.terminate(nil) }
}
