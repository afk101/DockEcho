import AppKit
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
        view.appShortcuts.defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        view.appShortcuts.open = { [weak self] in self?.received.append(($0, $1)) }
        view.appShortcuts.unavailable = { [weak self] in self?.failures += 1 }
        view.appShortcuts.chooseDirectory = { _ in XCTFail("Unexpected picker") }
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

    private func menu(_ id: String, enabled: Bool, kind: DockItem.Kind = .app,
                      running: Bool = false, actualID: String? = nil) throws -> NSMenu {
        view.appShortcuts.defaults.set(enabled, forKey: "appShortcutsEnabled")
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
