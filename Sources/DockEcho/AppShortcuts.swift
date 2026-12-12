import AppKit

/// Only send a new-window request to applications that understand it.
enum AppLaunch: Equatable {
    case arguments([String])
    case open(URL)

    static func newWindow(for id: String) -> AppLaunch? {
        switch id {
        case VSCodeHistoryLayout.bundleID, AppShortcutConstants.cursor:
            return .arguments([AppShortcutConstants.newWindow])
        case AppShortcutConstants.chrome, AppShortcutConstants.edge:
            return .browserWindow()
        case AppShortcutConstants.terminal, AppShortcutConstants.iTerm:
            return .open(FileManager.default.homeDirectoryForCurrentUser)
        default:
            return nil
        }
    }

    static func browserWindow(options: [String] = []) -> AppLaunch {
        .arguments([AppShortcutConstants.newWindow] + options + [AppShortcutConstants.blankPage])
    }

    func perform(in application: URL) {
        let config = NSWorkspace.OpenConfiguration()
        config.allowsRunningApplicationSubstitution = false
        let completion: (NSRunningApplication?, Error?) -> Void = { _, error in
            if let error { DispatchQueue.main.async { NSApp.presentError(error) } }
        }
        switch self {
        case .arguments(let arguments):
            // LaunchServices ignores arguments for an already-running process. Chromium and
            // Electron forward a second instance's command line to the existing instance.
            config.createsNewApplicationInstance = true
            config.arguments = arguments
            NSWorkspace.shared.openApplication(at: application, configuration: config, completionHandler: completion)
        case .open(let url):
            NSWorkspace.shared.open([url], withApplicationAt: application, configuration: config,
                                    completionHandler: completion)
        }
    }
}

extension DockActions {
    /// Returned true means the app supports this request, not that its new window is ready.
    @discardableResult
    static func openNewWindow(_ item: DockItem) -> Bool {
        guard item.kind == .app, let request = AppLaunch.newWindow(for: item.id) else { return false }
        request.perform(in: item.url)
        return true
    }
}

extension IconsView {
    private struct LaunchRequest {
        let app: URL
        let command: AppLaunch
    }

    func addAppShortcuts(to menu: NSMenu, for item: DockItem) {
        guard item.kind == .app, UserDefaults.standard.bool(forKey: AppShortcutConstants.enabledKey),
              let newWindow = AppLaunch.newWindow(for: item.id) else { return }
        addLaunch("新建窗口", command: newWindow, application: item.url, to: menu)
        if item.id == AppShortcutConstants.chrome || item.id == AppShortcutConstants.edge {
            let chrome = item.id == AppShortcutConstants.chrome
            let option = chrome ? AppShortcutConstants.incognito : AppShortcutConstants.inPrivate
            let title = chrome ? "新建无痕窗口" : "新建 InPrivate 窗口"
            addLaunch(title, command: .browserWindow(options: [option]), application: item.url, to: menu)
        }
        menu.addItem(.separator())
    }

    private func addLaunch(_ title: String, command: AppLaunch, application: URL, to menu: NSMenu) {
        let row = menu.addItem(withTitle: title, action: #selector(performLaunch(_:)), keyEquivalent: "")
        row.representedObject = LaunchRequest(app: application, command: command)
        row.target = self
    }

    @objc private func performLaunch(_ sender: NSMenuItem) {
        guard let request = sender.representedObject as? LaunchRequest else { return }
        request.command.perform(in: request.app)
    }
}
