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
            return .arguments([AppShortcutConstants.newWindow, AppShortcutConstants.blankPage])
        case AppShortcutConstants.terminal, AppShortcutConstants.iTerm:
            return .open(FileManager.default.homeDirectoryForCurrentUser)
        default:
            return nil
        }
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
    func addAppShortcuts(to menu: NSMenu, for item: DockItem) {
        guard item.kind == .app, UserDefaults.standard.bool(forKey: AppShortcutConstants.enabledKey),
              AppLaunch.newWindow(for: item.id) != nil else { return }
        let row = menu.addItem(withTitle: "新建窗口", action: #selector(openNewWindow(_:)), keyEquivalent: "")
        row.representedObject = item
        row.target = self
        menu.addItem(.separator())
    }

    @objc private func openNewWindow(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? DockItem else { return }
        DockActions.openNewWindow(item)
    }
}
