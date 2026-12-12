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

    /// Re-read the clicked bundle: Bundle(url:) may still describe a previous installation.
    static func matches(_ item: DockItem) -> Bool { information(for: item) != nil }

    static func information(for item: DockItem) -> [String: Any]? {
        guard item.kind == .app, item.installationCurrent, item.url.isFileURL, item.url.host?.isEmpty != false,
              item.url.pathExtension.lowercased() == "app",
              let info = CFBundleCopyInfoDictionaryForURL(item.url as CFURL) as? [String: Any],
              info["CFBundleIdentifier"] as? String == item.id,
              let kind = info["CFBundlePackageType"] as? String else { return nil }
        // The system Finder is a FNDR package, not a regular APPL bundle.
        if kind == TrashMenuConstants.finderPackage {
            guard item.id == TrashMenuConstants.finderID,
                  item.url.resolvingSymlinksInPath().path == TrashMenuConstants.finderURL.path else { return nil }
        } else if kind != "APPL" { return nil }
        // The same ToDesktop identifier may also be used by a renamed product.
        if item.id == AppShortcutConstants.cursor,
           info["CFBundleName"] as? String != AppShortcutConstants.cursorName { return nil }
        return info
    }

    // The panel's file type filter and a trailing slash are not proof of a directory.
    static func isLocalDirectory(_ url: URL) -> Bool {
        guard url.isFileURL, url.host?.isEmpty != false, url.path.hasPrefix("/"),
              url.user == nil, url.password == nil, url.port == nil, url.query == nil, url.fragment == nil,
              !url.path.utf8.contains(0) else { return false }
        let current = URL(fileURLWithPath: url.path, isDirectory: true)
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .volumeIsLocalKey,
                                         .isReadableKey, .isExecutableKey]
        guard let values = try? current.resourceValues(forKeys: keys) else { return false }
        return values.isDirectory == true && values.isSymbolicLink == false && values.volumeIsLocal == true
            && values.isReadable == true && values.isExecutable == true
    }

    func isAvailable(for item: DockItem) -> Bool {
        guard Self.matches(item) else { return false }
        switch item.id {
        case AppShortcutConstants.docker:
            return self == .open(AppShortcutConstants.dashboard)
        case AppShortcutConstants.terminal, AppShortcutConstants.iTerm:
            guard case .open(let url) = self else { return false }
            return Self.isLocalDirectory(url)
        default:
            guard case .arguments = self else { return false }
            return Self.newWindow(for: item.id) != nil
        }
    }

    func perform(in application: URL) {
        let config = NSWorkspace.OpenConfiguration()
        config.allowsRunningApplicationSubstitution = false
        let request = PresentationRequest()
        if !request.isCurrent { config.promptsUserIfNeeded = false }
        let completion: (NSRunningApplication?, Error?) -> Void = { _, error in request.report(error) }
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
        guard let request = AppLaunch.newWindow(for: item.id), request.isAvailable(for: item) else { return false }
        request.perform(in: item.url)
        return true
    }
}

final class AppShortcutMenu: NSObject {
    var defaults = UserDefaults.standard
    var profiles = BrowserProfiles()
    var dockerInstances: () -> [URL?] = {
        NSRunningApplication.runningApplications(withBundleIdentifier: AppShortcutConstants.docker)
            .filter { !$0.isTerminated }.map { $0.isFinishedLaunching ? $0.bundleURL : nil }
    }
    var hide: (DockItem) -> Bool = { item in
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: item.id)
        guard let app = apps.first(where: { !$0.isTerminated && $0.isFinishedLaunching &&
            $0.bundleURL?.standardizedFileURL.path == item.url.standardizedFileURL.path })
        else { return false }
        return app.isHidden || app.hide()
    }
    var open: (AppLaunch, URL) -> Void = { $0.perform(in: $1) }
    var chooseDirectory: (@escaping (URL) -> Void) -> Void = { selected in
        let panel = NSOpenPanel()
        panel.prompt = "打开"
        panel.message = "选择一个本地文件夹。"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { response in
            if response == .OK, let url = panel.url { selected(url) }
        }
    }
    var unavailable: () -> Void = {
        let alert = NSAlert()
        alert.messageText = "应用或所选项目已不可用"
        alert.informativeText = "请重新打开快捷菜单并选择。"
        alert.runModal()
    }

    private var enabled: Bool {
        defaults.object(forKey: AppShortcutConstants.enabledKey) as? Bool ?? AppShortcutConstants.enabledDefault
    }

    private var showsProfiles: Bool {
        !defaults.presentationProtected &&
            (defaults.object(forKey: AppShortcutConstants.profilesKey) as? Bool ?? AppShortcutConstants.profilesDefault)
    }

    func add(to menu: NSMenu, for item: DockItem) {
        guard enabled, item.kind == .app else { return }
        if let window = AppLaunch.newWindow(for: item.id), AppLaunch.matches(item) {
            addWindowActions(window, to: menu, for: item)
        } else if AppShortcutConstants.chatIDs.contains(item.id), AppLaunch.matches(item) {
            addPrivacy(to: menu, for: item)
        } else if item.id == AppShortcutConstants.docker, AppLaunch.matches(item) {
            addDocker(to: menu, for: item)
        } else {
            return
        }
        menu.addItem(.separator())
    }

    private func addWindowActions(_ newWindow: AppLaunch, to menu: NSMenu, for item: DockItem) {
        add("新建窗口", to: menu) { self.launch(newWindow, for: item) }
        if item.id == AppShortcutConstants.chrome || item.id == AppShortcutConstants.edge {
            let chrome = item.id == AppShortcutConstants.chrome
            let option = chrome ? AppShortcutConstants.incognito : AppShortcutConstants.inPrivate
            let title = chrome ? "新建无痕窗口" : "新建 InPrivate 窗口"
            add(title, to: menu) { self.launch(.browserWindow(options: [option]), for: item) }
            addProfiles(to: menu, for: item)
        } else if !defaults.presentationProtected,
                  item.id == AppShortcutConstants.terminal || item.id == AppShortcutConstants.iTerm {
            add("在文件夹中打开…", to: menu) {
                guard !self.defaults.presentationProtected else { return }
                let request = PresentationRequest(defaults: self.defaults)
                self.chooseDirectory { if request.isCurrent { self.launch(.open($0), for: item) } }
            }
        }
    }

    private func addDocker(to menu: NSMenu, for item: DockItem) {
        // This is the local Desktop application, not the engine or a container health check.
        let instances = dockerInstances()
        let status: String
        let selected = item.url.standardizedFileURL.path
        if !instances.isEmpty && instances.allSatisfy({ $0?.standardizedFileURL.path == selected }) {
            status = "已启动"
        } else {
            status = instances.isEmpty && !item.isRunning ? "未启动" : "状态未知"
        }
        let label = menu.addItem(withTitle: "Docker Desktop：\(status)", action: nil, keyEquivalent: "")
        label.isEnabled = false
        add("打开 Docker 面板", to: menu) {
            self.launch(.open(AppShortcutConstants.dashboard), for: item)
        }
    }

    private func addPrivacy(to menu: NSMenu, for item: DockItem) {
        if item.isRunning {
            add("快速隐藏", to: menu) {
                guard AppLaunch.matches(item), self.hide(item) else { return self.unavailable() }
            }
        }
        guard !defaults.presentationProtected else { return }
        let key = AppShortcutConstants.excludedPreviewsKey
        let excluded = defaults.stringArray(forKey: key)?.contains(item.id) == true
        add(excluded ? "恢复窗口预览" : "停用窗口预览", to: menu) {
            // Apply the displayed intent to the latest list, preserving changes from the privacy page.
            guard AppLaunch.matches(item), var ids = (self.defaults.object(forKey: key) ?? []) as? [String]
            else { return self.unavailable() }
            if excluded { ids.removeAll { $0 == item.id } }
            else if !ids.contains(item.id) { ids.append(item.id) }
            self.defaults.set(ids, forKey: key)
        }
    }

    private func addProfiles(to menu: NSMenu, for item: DockItem) {
        guard showsProfiles else { return }
        let entries = profiles.read(for: item.id)
        guard !entries.isEmpty else { return }
        let submenu = NSMenu()
        for profile in entries {
            let duplicate = entries.contains { $0.name == profile.name && $0.directory != profile.directory }
            let title = duplicate ? "\(profile.name)（\(profile.directory)）" : profile.name
            add(title, to: submenu) {
                guard self.showsProfiles else { return }
                // Chromium could create a new profile if the directory vanished since the menu opened.
                guard self.profiles.read(for: item.id).contains(where: profile.matches) else { return self.unavailable() }
                let option = AppShortcutConstants.profileOption + profile.directory
                self.launch(.browserWindow(options: [option]), for: item)
            }
        }
        menu.addItem(withTitle: "使用个人资料", action: nil, keyEquivalent: "").submenu = submenu
    }

    private func launch(_ request: AppLaunch, for item: DockItem) {
        guard enabled else { return }
        guard request.isAvailable(for: item) else { return unavailable() }
        open(request, item.url)
    }

    private func add(_ title: String, to menu: NSMenu, action: @escaping () -> Void) {
        let row = menu.addItem(withTitle: title, action: #selector(performShortcut(_:)), keyEquivalent: "")
        row.representedObject = action
        row.target = self
    }

    @objc private func performShortcut(_ sender: NSMenuItem) {
        guard enabled, let action = sender.representedObject as? () -> Void else { return }
        action()
    }
}
