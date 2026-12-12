import AppKit
import SwiftUI
import XCTest
@testable import DockEcho

final class AppShortcutMenuTests: XCTestCase {
    private let suite = "DockEcho.AppShortcuts." + UUID().uuidString
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var view: IconsView!
    private var received: [(AppLaunch, URL)] = []
    private var failures = 0

    override func setUpWithError() throws {
        _ = NSApplication.shared
        view = IconsView(frame: NSRect(x: 0, y: 0, width: 180, height: 90))
        view.defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        view.appShortcuts.profiles = BrowserProfiles(support: root, managedDirectory: { _ in false })
        view.appShortcuts.open = { [weak self] in self?.received.append(($0, $1)) }
        view.appShortcuts.unavailable = { [weak self] in self?.failures += 1 }
        view.appShortcuts.chooseDirectory = { _ in XCTFail("Unexpected picker") }
        view.appShortcuts.hide = { _ in XCTFail("Unexpected hide"); return false }
        view.appShortcuts.dockerInstances = { [] }
    }

    override func tearDownWithError() throws {
        view.appShortcuts.defaults.removePersistentDomain(forName: suite)
        view = nil
        if FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
    }

    private func bundle(_ id: String, at app: URL) throws {
        let contents = app.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let plist = ["CFBundleIdentifier": id, "CFBundlePackageType": "APPL", "CFBundleName": "Cursor"]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
    }

    private func menu(_ id: String, enabled: Bool? = nil, kind: DockItem.Kind = .app,
                      running: Bool = false, actualID: String? = nil) throws -> NSMenu {
        if let enabled { view.appShortcuts.defaults.set(enabled, forKey: "appShortcutsEnabled") }
        let app = root.appendingPathComponent(id + ".app", isDirectory: true)
        try bundle(actualID ?? id, at: app)
        let item = DockItem(id: id, url: app, name: "Example", isRunning: running, kind: kind)
        view.configure(items: [item], settings: DockSettings())
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: NSPoint(x: 90, y: 35),
            modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        return try XCTUnwrap(view.menu(for: event))
    }

    private func click(_ title: String, in menu: NSMenu) throws {
        let row = try XCTUnwrap(menu.item(withTitle: title))
        menu.performActionForItem(at: menu.index(of: row))
    }

    func testNewWindowIsOptInAndLimitedToSupportedApplications() throws {
        for id in ["com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "com.google.Chrome",
                   "com.microsoft.edgemac", "com.apple.Terminal", "com.googlecode.iterm2"] {
            XCTAssertNil(try menu(id, enabled: false).item(withTitle: "新建窗口"), id)
            XCTAssertNotNil(try menu(id, enabled: true).item(withTitle: "新建窗口")?.action, id)
        }
        XCTAssertNil(try menu("org.example.Editor", enabled: true).item(withTitle: "新建窗口"))
        XCTAssertNil(try menu("com.microsoft.VSCode", enabled: true, kind: .folder).item(withTitle: "新建窗口"))
    }

    func testOnlyTerminalsOfferDirectorySelection() throws {
        for id in ["com.apple.Terminal", "com.googlecode.iterm2"] {
            XCTAssertNotNil(try menu(id, enabled: true).item(withTitle: "在文件夹中打开…")?.action)
            XCTAssertNil(try menu(id, enabled: false).item(withTitle: "在文件夹中打开…"))
        }
        XCTAssertNil(try menu("com.microsoft.VSCode", enabled: true).item(withTitle: "在文件夹中打开…"))
    }

    func testTerminalSendsOneLocalDirectoryToTheSelectedBundleOnly() throws {
        let folder = root.appendingPathComponent("示例 Project", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("notes.txt")
        try Data().write(to: file)
        let link = root.appendingPathComponent("Alias")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder)
        for id in ["com.apple.Terminal", "com.googlecode.iterm2"] {
            let menu = try menu(id, enabled: true)
            let app = try XCTUnwrap(view.items.first?.url)
            let title = "在文件夹中打开…"
            view.appShortcuts.chooseDirectory = { _ in } // cancelled
            try click(title, in: menu)
            for url in [file, link, folder.appendingPathComponent("Missing"), URL(string: "file://remote/share")!] {
                view.appShortcuts.chooseDirectory = { $0(url) }
                try click(title, in: menu)
            }
            XCTAssertTrue(received.isEmpty)
            view.appShortcuts.chooseDirectory = { $0(folder) }
            try click(title, in: menu)
            XCTAssertEqual(received.map(\.0), [.open(folder)])
            XCTAssertEqual(received.map(\.1), [app])
            received.removeAll()
            view.appShortcuts.chooseDirectory = { [weak self] callback in
                try? self?.bundle("org.example.Other", at: app)
                callback(folder)
            }
            try click(title, in: menu)
            XCTAssertTrue(received.isEmpty)
            XCTAssertFalse(DockActions.openNewWindow(view.items[0]))
        }
        XCTAssertEqual(failures, 10)
    }

    func testDisabledUnsupportedAndMismatchedAppsKeepOrdinaryMenu() throws {
        let base = ["Example", "|", "Open", "Show in Finder"]
        for menu in [try menu("com.google.Chrome", enabled: false),
                     try menu("org.example.Other", enabled: true),
                     try menu("com.apple.Terminal", enabled: true, actualID: "org.example.Other")] {
            XCTAssertEqual(menu.items.map { $0.isSeparatorItem ? "|" : $0.title }, base)
        }
    }

    private func makeProfiles(_ folder: String) throws -> URL {
        let data = root.appendingPathComponent(folder, isDirectory: true)
        for key in ["Default", "Profile 2", "Profile 10", "Guest Profile", "Other", "Profile 3", "Profile 4"] {
            try FileManager.default.createDirectory(at: data.appendingPathComponent(key), withIntermediateDirectories: true)
        }
        let cache: [String: Any] = [
            "Default": ["name": "日常"], "Profile 2": ["name": "工作"], "Profile 10": ["name": "工作"],
            "Guest Profile": ["name": "访客"], "Other": ["name": "未知"], "Profile 6": ["name": "已移除"],
            "file://remote/share": ["name": "远端"], "Profile 7": ["name": 7],
            "Profile 3": ["name": "远端", "remoteAuthority": "remote"],
            "Profile 4": ["name": "未知路径", "path": "/elsewhere"]
        ]
        let state = data.appendingPathComponent("Local State")
        try JSONSerialization.data(withJSONObject: ["profile": ["info_cache": cache]]).write(to: state)
        return state
    }

    func testPresentationClearsNativeProfileMenusAndCancelsDirectorySelection() throws {
        let prefs = view.defaults
        let privacy = PreviewPrivacy(defaults: prefs)
        prefs.set(true, forKey: AppShortcutConstants.profilesKey)
        var reads = [String]()
        view.appShortcuts.profiles.managedDirectory = { reads.append($0); return false }
        var selected: ((URL) -> Void)?
        view.appShortcuts.chooseDirectory = { selected = $0 }
        try click("在文件夹中打开…", in: menu(AppShortcutConstants.terminal, enabled: true))
        let browsers = [(AppShortcutConstants.chrome, "Google/Chrome"), (AppShortcutConstants.edge, "Microsoft Edge")]
        var retained = [NSMenu]()
        for (id, path) in browsers {
            _ = try makeProfiles(path)
            let parent = try menu(id)
            let sub = try XCTUnwrap(parent.item(withTitle: "使用个人资料")?.submenu)
            XCTAssertTrue(sub.items.contains { $0.title == "工作（Profile 2）" })
            retained.append(sub)
        }
        XCTAssertEqual(reads.count, 2)
        privacy.presentationProtected = true
        XCTAssertTrue(retained.allSatisfy { $0.items.isEmpty })
        XCTAssertNil(try menu(AppShortcutConstants.terminal).item(withTitle: "在文件夹中打开…"))
        for (id, _) in browsers {
            let safe = try menu(id)
            XCTAssertNil(safe.item(withTitle: "使用个人资料"))
            XCTAssertNotNil(safe.item(withTitle: "新建窗口"))
            XCTAssertNotNil(safe.item(withTitle: "Open"))
        }
        XCTAssertEqual(reads.count, 2)
        privacy.presentationProtected = false
        try XCTUnwrap(selected)(root)
        XCTAssertTrue(received.isEmpty)
        XCTAssertTrue(retained.allSatisfy { $0.items.isEmpty })
        XCTAssertEqual(reads.count, 2)
        XCTAssertNotNil(try menu(AppShortcutConstants.chrome).item(withTitle: "使用个人资料"))
        XCTAssertEqual(reads.count, 3)
    }

    func testProfileSelectionIsSeparateAndSendsTheDirectoryNotDisplayName() throws {
        for (id, path) in [("com.google.Chrome", "Google/Chrome"), ("com.microsoft.edgemac", "Microsoft Edge")] {
            _ = try makeProfiles(path)
            let prefs = view.appShortcuts.defaults
            prefs.set(false, forKey: "appShortcutBrowserProfilesEnabled")
            XCTAssertNil(try menu(id, enabled: true).item(withTitle: "使用个人资料"))
            prefs.set(true, forKey: "appShortcutBrowserProfilesEnabled")
            XCTAssertNil(try menu(id, enabled: false).item(withTitle: "使用个人资料"))
            let sub = try XCTUnwrap(menu(id, enabled: true).item(withTitle: "使用个人资料")?.submenu)
            XCTAssertEqual(sub.items.map(\.title), ["日常", "工作（Profile 2）", "工作（Profile 10）"])
            try click("工作（Profile 2）", in: sub)
            XCTAssertEqual(received.map(\.0), [.arguments(["--new-window", "--profile-directory=Profile 2", "about:blank"])])
            XCTAssertEqual(received.map(\.1), [view.items[0].url])
            received.removeAll()
            prefs.set(false, forKey: "appShortcutBrowserProfilesEnabled")
            try click("日常", in: sub)
            XCTAssertTrue(received.isEmpty)
        }
    }

    func testNoProfileLookupWhenDisabledAndNoFallbackOnUnknownOrUnreadableData() throws {
        var reads = [String]()
        let id = "com.google.Chrome"
        let prefs = view.appShortcuts.defaults
        view.appShortcuts.profiles.managedDirectory = { reads.append($0); return false }
        let state = try makeProfiles("Google/Chrome")
        func missing(_ id: String, enabled: Bool = true) throws {
            let menu = try self.menu(id, enabled: enabled)
            XCTAssertNil(menu.item(withTitle: "使用个人资料"))
            XCTAssertEqual(menu.item(withTitle: "新建窗口") != nil, enabled)
        }
        try missing(id)
        prefs.set(true, forKey: "appShortcutBrowserProfilesEnabled")
        try missing(id, enabled: false)
        try missing("com.apple.Terminal")
        XCTAssertTrue(reads.isEmpty)
        try missing("com.microsoft.edgemac") // Chrome has profiles, Edge has none.
        XCTAssertEqual(reads, ["com.microsoft.edgemac"])
        view.appShortcuts.profiles.managedDirectory = { _ in true }
        try missing(id)
        view.appShortcuts.profiles.managedDirectory = { _ in false }
        let fm = FileManager.default
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: state.path)
        try missing(id)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: state.path)
        let saved = root.appendingPathComponent("Other State")
        try fm.moveItem(at: state, to: saved)
        try fm.createSymbolicLink(at: state, withDestinationURL: saved)
        try missing(id)
        try fm.removeItem(at: state)
        for value in ["{}", "{", #"{"profile":{"info_cache":{}}}"#] {
            try Data(value.utf8).write(to: state)
            try missing(id)
        }
        XCTAssertTrue(received.isEmpty)
    }

    func testProfileIsRecheckedAfterOpeningMenu() throws {
        let fm = FileManager.default
        let state = try makeProfiles("Google/Chrome")
        let id = "com.google.Chrome"
        view.appShortcuts.defaults.set(true, forKey: "appShortcutBrowserProfilesEnabled")
        let sub = try XCTUnwrap(menu(id, enabled: true, running: true).item(withTitle: "使用个人资料")?.submenu)
        let dir = state.deletingLastPathComponent().appendingPathComponent("Default")
        let old = root.appendingPathComponent("Previous")
        try fm.moveItem(at: dir, to: old)
        try click("日常", in: sub)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false)
        try click("日常", in: sub) // same name and path, different directory
        try fm.removeItem(at: dir)
        try fm.createSymbolicLink(at: dir, withDestinationURL: old)
        try click("日常", in: sub)
        try fm.removeItem(at: state)
        try click("工作（Profile 2）", in: sub)
        XCTAssertEqual(failures, 4)
        XCTAssertTrue(received.isEmpty)
    }

    func testMenuInvalidatesTheSamePrivacyObjectAndRespectsPageEdits() throws {
        let id = "com.tencent.xinWeChat"
        let privacy = PreviewPrivacy(defaults: view.defaults)
        var invalidations = 0
        let subscription = privacy.invalidated.sink { invalidations += 1 }
        defer { subscription.cancel() }
        try click("停用窗口预览", in: menu(id, enabled: true))
        XCTAssertEqual(privacy.rules.excludedApps, [id])
        privacy.excludeApp(id, false)
        XCTAssertNotNil(try menu(id).item(withTitle: "停用窗口预览"))
        XCTAssertEqual(invalidations, 2)
        XCTAssertTrue(received.isEmpty)
    }

    func testPrivacyExclusionsArePerAppAndSurviveReopening() throws {
        let ids = ["com.tencent.xinWeChat", "com.electron.lark"]
        let key = "excludedPreviewBundleIDs"
        let other = "org.example.Other"
        view.appShortcuts.defaults.set([other], forKey: key)
        for id in ids {
            XCTAssertNil(try menu(id, enabled: false, running: true).item(withTitle: "快速隐藏"))
            let stopped = try menu(id, enabled: true)
            XCTAssertNil(stopped.item(withTitle: "快速隐藏"))
            XCTAssertNil(stopped.item(withTitle: "新建窗口"))
            try click("停用窗口预览", in: stopped)
            view.appShortcuts.defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            XCTAssertNotNil(try menu(id, enabled: true).item(withTitle: "恢复窗口预览"))
        }
        XCTAssertEqual(Set(view.appShortcuts.defaults.stringArray(forKey: key) ?? []), Set(ids + [other]))
        try click("恢复窗口预览", in: menu(ids[0], enabled: true))
        XCTAssertEqual(Set(view.appShortcuts.defaults.stringArray(forKey: key) ?? []), [ids[1], other])
        XCTAssertNil(try menu(other, enabled: true).item(withTitle: "恢复窗口预览"))
        XCTAssertTrue(received.isEmpty)
    }

    func testHideTargetsOnlyTheRunningChatAndLeavesOrdinaryCommands() throws {
        var hidden = [String]()
        view.appShortcuts.hide = { hidden.append($0.id); return true }
        for id in ["com.tencent.xinWeChat", "com.electron.lark"] {
            let running = try menu(id, enabled: true, running: true)
            XCTAssertEqual(running.items.suffix(4).map(\.title), ["Show", "Show in Finder", "Hide", "Quit"])
            try click("快速隐藏", in: running)
            XCTAssertEqual(hidden, [id])
            hidden.removeAll()
            try bundle("org.example.Other", at: view.items[0].url)
            try click("快速隐藏", in: running)
            XCTAssertTrue(hidden.isEmpty)
        }
        XCTAssertTrue(received.isEmpty)
        XCTAssertEqual(failures, 2)
    }

    func testDashboardIsOptInAndSentToTheChosenDockerDesktop() throws {
        let id = "com.docker.docker"
        let title = "打开 Docker 面板"
        XCTAssertNil(try menu(id, enabled: false).item(withTitle: title))
        XCTAssertNil(try menu("org.example.Docker", enabled: true).item(withTitle: title))
        let enabled = try menu(id, enabled: true)
        XCTAssertNil(enabled.item(withTitle: "新建窗口"))
        XCTAssertTrue(received.isEmpty)
        try click(title, in: enabled)
        XCTAssertEqual(received.map(\.0), [.open(try XCTUnwrap(URL(string: "docker-desktop://dashboard/apps")))])
        XCTAssertEqual(received.map(\.1), [view.items[0].url])
    }

    func testDockerStatusIsOnlyTheSelectedDesktopApplication() throws {
        let id = "com.docker.docker"
        let app = root.appendingPathComponent(id + ".app", isDirectory: true)
        var queries = 0
        var instances = [URL?]()
        view.appShortcuts.dockerInstances = { queries += 1; return instances }
        _ = try menu(id, enabled: false)
        _ = try menu(id, enabled: true, actualID: "org.example.Other")
        XCTAssertEqual(queries, 0)
        func check(_ status: String, running: Bool = false) throws {
            let menu = try self.menu(id, enabled: true, running: running)
            let label = try XCTUnwrap(menu.item(withTitle: "Docker Desktop：" + status))
            XCTAssertFalse(label.isEnabled)
            XCTAssertNil(label.action)
            XCTAssertTrue(received.isEmpty)
        }
        try check("未启动")
        try check("状态未知", running: true)
        instances = [nil]
        try check("状态未知")
        instances = [root.appendingPathComponent("Other.app")]
        try check("状态未知")
        instances = [app]
        try check("已启动")
        instances = [app, app]
        try check("已启动")
        for other in [nil, root.appendingPathComponent("Other.app")] {
            instances = [app, other]
            try check("状态未知", running: true)
            instances = [other, app]
            try check("状态未知")
        }
        XCTAssertEqual(queries, 10)
    }

    @MainActor func testHostedSettingsDriveTheNextMenuAndReopenInTheSameSuite() throws {
        func page(_ scheme: ColorScheme, width: CGFloat) throws -> NSPanel {
            let reader = try XCTUnwrap(UserDefaults(suiteName: suite))
            let host = NSHostingView(rootView: AppShortcutSettingsPage().defaultAppStorage(reader)
                .environment(\.colorScheme, scheme).frame(width: width))
            XCTAssertEqual(host.fittingSize.width, width)
            let panel = NSPanel(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.contentView = host
            host.layoutSubtreeIfNeeded()
            XCTAssertFalse(panel.isVisible)
            return panel
        }
        func switches(_ node: NSView) -> [NSSwitch] {
            if let control = node as? NSSwitch { return [control] }
            return node.subviews.flatMap(switches).sorted {
                $0.convert($0.bounds, to: nil).midY > $1.convert($1.bounds, to: nil).midY
            }
        }
        _ = try makeProfiles("Google/Chrome")
        let id = "com.google.Chrome"
        let light = try page(.light, width: 340)
        let controls = switches(try XCTUnwrap(light.contentView))
        XCTAssertEqual(controls.map(\.state), [.off, .off])
        let master = try XCTUnwrap(controls.first)
        let profiles = try XCTUnwrap(controls.last)
        XCTAssertFalse(profiles.isEnabled)
        XCTAssertNil(try menu(id).item(withTitle: "新建窗口"))
        master.performClick(nil)
        light.contentView?.layoutSubtreeIfNeeded()
        XCTAssertNotNil(try menu(id).item(withTitle: "新建窗口"))
        XCTAssertNil(try menu(id).item(withTitle: "使用个人资料"))
        XCTAssertTrue(profiles.isEnabled)
        profiles.performClick(nil)
        XCTAssertNotNil(try menu(id).item(withTitle: "使用个人资料")?.submenu)
        master.performClick(nil)
        XCTAssertNil(try menu(id).item(withTitle: "新建窗口"))
        XCTAssertFalse(light.isVisible)
        let dark = try page(.dark, width: 520)
        let reopened = switches(try XCTUnwrap(dark.contentView))
        XCTAssertEqual(reopened.map(\.state), [.off, .on])
        XCTAssertGreaterThan(light.frame.height, dark.frame.height)
        try XCTUnwrap(reopened.first).performClick(nil)
        XCTAssertNotNil(try menu(id).item(withTitle: "使用个人资料")?.submenu)
        XCTAssertFalse(dark.isVisible)
    }

    func testPrivateWindowMatchesBrowserAndOthersDoNotOfferIt() throws {
        for (id, title) in [("com.google.Chrome", "新建无痕窗口"), ("com.microsoft.edgemac", "新建 InPrivate 窗口")] {
            let enabled = try menu(id, enabled: true)
            XCTAssertNotNil(enabled.item(withTitle: title)?.action)
            XCTAssertNil(enabled.item(withTitle: "使用个人资料"))
            XCTAssertNil(try menu(id, enabled: false).item(withTitle: title))
            XCTAssertNil(try menu("com.microsoft.VSCode", enabled: true).item(withTitle: title))
        }
    }
}
