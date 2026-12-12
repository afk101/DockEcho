import AppKit
import XCTest
@testable import DockEcho

final class ProjectMenuTests: XCTestCase {
    private let suite = "DockEcho.ProjectMenu." + UUID().uuidString
    private var defaults: UserDefaults!
    private var root: URL!

    override func setUpWithError() throws {
        _ = NSApplication.shared
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suite)
        try FileManager.default.removeItem(at: root)
    }

    private func app(_ id: String) throws -> DockItem {
        let url = root.appendingPathComponent(id + ".app")
        let contents = url.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let info = ["CFBundleIdentifier": id, "CFBundlePackageType": "APPL", "CFBundleExecutable": "fixture",
                    "CFBundleShortVersionString": "1.121.0"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        return DockItem(id: id, url: url, name: id, isRunning: false, kind: .app)
    }

    private func folder(_ path: String) throws -> URL {
        let url = root.appendingPathComponent(path, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @MainActor
    func testPinsPersistPerApplicationAndCanBeRemovedWhenOffline() throws {
        // Make the test app portable so its recent projects never come from the login account.
        _ = try folder("code-portable-data")
        let finder = try app("com.apple.finder")
        let code = try app("com.microsoft.VSCode")
        let store = try XCTUnwrap(AppProjects(app: finder, defaults: defaults))
        let first = try folder("A/demo"), second = try folder("B/demo")
        let link = root.appendingPathComponent("Alias", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: first)
        XCTAssertFalse(store.pin(first))
        defaults.set(true, forKey: ProjectMenuPreference.pinningKey)
        XCTAssertTrue(store.pin(first))
        XCTAssertTrue(store.pin(link))
        XCTAssertTrue(store.pin(second))
        XCTAssertFalse(store.pin(URL(string: "https://example.com/")!))
        let icons = IconsView()
        func menu(_ item: DockItem) throws -> NSMenu {
            let menu = NSMenu()
            icons.addRecentProjects(to: menu, for: item, defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
            return menu
        }
        XCTAssertEqual(try menu(finder).items.compactMap(\.toolTip), [first.path, second.path])
        XCTAssertTrue(try menu(code).items.compactMap(\.toolTip).isEmpty)
        let names = try menu(finder).items.prefix(2).map(\.title)
        XCTAssertEqual(names, ["demo — A", "demo — B"])

        try FileManager.default.removeItem(at: first)
        XCTAssertEqual(try menu(finder).items.compactMap(\.toolTip), [second.path])
        let remove = try XCTUnwrap(menu(finder).item(withTitle: "取消固定")?.submenu)
        XCTAssertEqual(remove.items.map(\.title), names)
        remove.performActionForItem(at: 0)
        XCTAssertEqual(store.pinned.map(\.url.path), [second.path])
        defaults.set(false, forKey: ProjectMenuPreference.pinningKey)
        XCTAssertTrue(try menu(finder).items.isEmpty)
        defaults.set(true, forKey: ProjectMenuPreference.pinningKey)
        XCTAssertEqual(try menu(finder).items.compactMap(\.toolTip), [second.path])
    }

    func testRejectsUnusableTypesAndRechecksStoredPins() throws {
        defaults.set(true, forKey: ProjectMenuPreference.pinningKey)
        let finder = try XCTUnwrap(AppProjects(app: app("com.apple.finder"), defaults: defaults))
        let xcode = try XCTUnwrap(AppProjects(app: app("com.apple.dt.Xcode"), defaults: defaults))
        let cursor = try XCTUnwrap(AppProjects(app: app("com.todesktop.230313mzl4w4u92"), defaults: defaults))
        let folder = try folder("Folder")
        let file = root.appendingPathComponent("Fake.xcodeproj")
        try Data().write(to: file)
        XCTAssertFalse(xcode.pin(file))
        XCTAssertFalse(xcode.pin(folder))
        XCTAssertFalse(xcode.pin(try self.folder("Package.swift")))
        XCTAssertFalse(finder.pin(file))
        XCTAssertFalse(cursor.pin(file))
        let workspace = root.appendingPathComponent("Saved.code-workspace")
        try Data("{}".utf8).write(to: workspace)
        XCTAssertTrue(cursor.pin(workspace))
        XCTAssertFalse(cursor.pin(URL(string: "file://example.org" + workspace.path)!))
        XCTAssertFalse(cursor.pin(URL(string: workspace.absoluteString + "?query")!))
        XCTAssertTrue(xcode.pin(try self.folder("Project.xcodeproj")))
        XCTAssertTrue(xcode.pin(try self.folder("Project.xcworkspace")))
        let manifest = root.appendingPathComponent("Folder/Package.swift")
        try Data().write(to: manifest)
        XCTAssertTrue(xcode.pin(manifest))
        XCTAssertEqual(xcode.pinned.count, 3)
        XCTAssertTrue(finder.pin(folder))
        XCTAssertTrue(finder.pin(folder))
        XCTAssertEqual(finder.pinned.count, 1)
        try FileManager.default.removeItem(at: folder)
        try Data().write(to: URL(fileURLWithPath: folder.path, isDirectory: false))
        // A path that changed type stays removable, but must no longer open as a folder.
        let replaced = try XCTUnwrap(finder.pinned.first)
        XCTAssertFalse(replaced.isAvailable)
        finder.unpin(replaced)
        XCTAssertTrue(finder.pinned.isEmpty)
    }
}
