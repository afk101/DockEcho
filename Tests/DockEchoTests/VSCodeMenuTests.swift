import AppKit
import XCTest
import SQLite3
import Darwin
@testable import DockEcho

final class VSCodeMenuTests: XCTestCase {
    func testRightClickUsesNextLimitAndKeepsOrdinaryMenuOnFailure() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        defer { try? fm.removeItem(at: root) }
        let app = root.appendingPathComponent("Code.app")
        let contents = app.appendingPathComponent("Contents")
        try fm.createDirectory(at: contents, withIntermediateDirectories: true)
        let plist = ["CFBundleIdentifier": "com.microsoft.VSCode", "CFBundlePackageType": "APPL",
                     "CFBundleShortVersionString": "1.121.0", "CFBundleExecutable": "fixture"]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        let storage = root.appendingPathComponent("code-portable-data/shared-data/sharedStorage")
        try fm.createDirectory(at: storage, withIntermediateDirectories: true)
        let dbFile = storage.appendingPathComponent("state.vscdb")
        let paths = ["A/demo", "B/demo", "Design Lab", "four", "five", "six"]
        let extra = (7...30).map { "项目\($0)" }
        let rows = try (paths + extra).map { path -> [String: String] in
            let dir = root.appendingPathComponent(path)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            return ["folderUri": dir.absoluteString]
        }
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbFile.path, &db), SQLITE_OK)
        let json = String(decoding: try JSONSerialization.data(withJSONObject: ["entries": rows]), as: UTF8.self)
        XCTAssertEqual(sqlite3_exec(db, "CREATE TABLE ItemTable(key TEXT, value TEXT); INSERT INTO ItemTable VALUES('history.recentlyOpenedPathsList','\(json)')", nil, nil, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_close(db), SQLITE_OK)

        let defaults = UserDefaults.standard
        let original = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(original, forName: UserDefaults.argumentDomain) }
        func limit(_ value: Int) {
            defaults.setVolatileDomain(original.merging([VSCodeRecentProjectLimit.key: value]) { _, v in v },
                                       forName: UserDefaults.argumentDomain)
        }

        let dock = DockWindow()
        func titles(id: String = "com.microsoft.VSCode", kind: DockItem.Kind = .app) throws -> [String] {
            let item = DockItem(id: id, url: app, name: "Code", isRunning: false, kind: kind)
            dock.update(items: [item], settings: DockSettings(), on: screen, centerTiles: true)
            let rootView = try XCTUnwrap(dock.contentView as? DockRootView)
            rootView.layoutSubtreeIfNeeded()
            let icons = rootView.icons, metrics = icons.metrics
            let pos = NSPoint(x: icons.bounds.midX, y: metrics.iconEdge + metrics.base / 2)
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: icons.convert(pos, to: nil),
                modifierFlags: [], timestamp: 0, windowNumber: dock.windowNumber, context: nil,
                eventNumber: 1, clickCount: 1, pressure: 1))
            return try XCTUnwrap(icons.menu(for: event)).items.map { $0.isSeparatorItem ? "|" : $0.title }
        }
        let base = ["Code", "|", "Open", "Show in Finder"]
        let five = ["Code", "|", "five", "four", "Design Lab", "demo — B",
                    "demo — A", "|", "Open", "Show in Finder"]
        XCTAssertEqual(defaults.vsCodeRecentProjectLimit, 5)
        XCTAssertEqual(try titles(), five)
        // Pinned folders stay above the recent list, even when no history is requested.
        defaults.setVolatileDomain(original.merging([
            "projectMenuPinning": true, VSCodeRecentProjectLimit.key: 0,
            "pinnedProjects.com.microsoft.VSCode": [root.appendingPathComponent("six").path],
        ]) { _, v in v }, forName: UserDefaults.argumentDomain)
        XCTAssertEqual(try titles(), ["Code", "|", "six", "|", "固定项目…", "取消固定", "|", "Open", "Show in Finder"])
        XCTAssertEqual(try titles(id: "com.microsoft.VSCodeInsiders"), base)
        limit(6)
        XCTAssertEqual(try titles(), Array(five.prefix(2)) + ["six"] + five.dropFirst(2))
        XCTAssertEqual(try titles(id: "com.microsoft.VSCodeInsiders"), base)
        XCTAssertEqual(try titles(kind: .folder), base)
        for count in [10, 15, 20, 25, 500] {
            limit(count)
            let additions = Array(extra.prefix(count - paths.count).reversed())
            XCTAssertEqual(try titles(), Array(five.prefix(2)) + additions + ["six"] + five.dropFirst(2))
        }
        // Backdate atime, then use a positive control to distinguish "not read" from "no atime updates".
        var times = [timeval(tv_sec: 1_000_000, tv_usec: 0), timeval(tv_sec: time(nil), tv_usec: 0)]
        XCTAssertEqual(utimes(dbFile.path, &times), 0)
        func accessed() -> Int {
            var metadata = stat()
            XCTAssertEqual(stat(dbFile.path, &metadata), 0)
            return metadata.st_atimespec.tv_sec
        }
        limit(0)
        XCTAssertEqual(try titles(), base)
        XCTAssertEqual(accessed(), times[0].tv_sec)
        func withPin(_ count: Int, enabled: Bool = true) {
            defaults.setVolatileDomain(original.merging([
                "projectMenuPinning": true, VSCodeRecentProjectLimit.key: count,
                "projectMenuRecents.com.microsoft.VSCode": enabled,
                "pinnedProjects.com.microsoft.VSCode": [root.appendingPathComponent("A/demo").path],
            ]) { _, v in v }, forName: UserDefaults.argumentDomain)
        }
        withPin(0)
        XCTAssertEqual(try titles(), ["Code", "|", "demo", "|", "固定项目…", "取消固定", "|", "Open", "Show in Finder"])
        withPin(2, enabled: false)
        XCTAssertEqual(try titles(), ["Code", "|", "demo", "|", "固定项目…", "取消固定", "|", "Open", "Show in Finder"])
        XCTAssertEqual(accessed(), times[0].tv_sec)
        withPin(2)
        XCTAssertEqual(try titles(), ["Code", "|", "demo — A", "|", "Design Lab", "demo — B", "|",
                                      "固定项目…", "从最近使用中固定", "取消固定", "|", "Open", "Show in Finder"])
        XCTAssertGreaterThan(accessed(), times[0].tv_sec)
        XCTAssertEqual(utimes(dbFile.path, &times), 0)
        limit(5)
        XCTAssertEqual(try titles(), five)
        XCTAssertGreaterThan(accessed(), times[0].tv_sec)
        limit(6)
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: dbFile.path)
        XCTAssertEqual(try titles(), base)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: dbFile.path)
        try Data().write(to: dbFile)
        XCTAssertEqual(try titles(), base)
        try fm.removeItem(at: dbFile)
        XCTAssertEqual(try titles(), base)
    }
}
