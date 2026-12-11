import XCTest
import SQLite3
@testable import DockEcho

final class VSCodeHistoryTests: XCTestCase {
    private var root: URL!
    private var app: URL { root.appendingPathComponent("Applications/Visual Studio Code.app") }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    private func source(_ version: String = "1.121.0") throws -> VSCodeHistory {
        try XCTUnwrap(VSCodeHistory(app: app, version: version, home: root))
    }

    private func folder(_ path: String) throws -> URL {
        let url = root.appendingPathComponent(path, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func seed(_ history: VSCodeHistory, _ object: Any) throws {
        try FileManager.default.createDirectory(at: history.database.deletingLastPathComponent(), withIntermediateDirectories: true)
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_open(history.database.path, &db), SQLITE_OK)
        let json = String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
        let sql = "CREATE TABLE IF NOT EXISTS ItemTable(key TEXT PRIMARY KEY, value BLOB); " +
            "REPLACE INTO ItemTable VALUES ('history.recentlyOpenedPathsList', '\(json.replacingOccurrences(of: "'", with: "''"))')"
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
    }

    func testSourceIsChosenByVersionAndAppLocation() throws {
        XCTAssertEqual(try source("1.117.0").database.path, root.path + "/Library/Application Support/Code/User/globalStorage/state.vscdb")
        XCTAssertEqual(try source("1.118.0").database.path, root.path + "/.vscode-shared/sharedStorage/state.vscdb")
        for v in ["1.99.0", "1.122.0", "1.121.0-insider", "unknown"] {
            XCTAssertNil(VSCodeHistory(app: app, version: v, home: root))
        }
        _ = try folder("Applications/code-portable-data")
        XCTAssertEqual(try source().database.path, root.path + "/Applications/code-portable-data/shared-data/sharedStorage/state.vscdb")
        XCTAssertEqual(try source("1.117.0").database.path, root.path + "/Applications/code-portable-data/user-data/User/globalStorage/state.vscdb")
    }

    func testNoFallbackOrSideEffectsOnEmptyMissingUnknownCorruptOrDenied() throws {
        let current = try source(), old = try source("1.117.0")
        let row = ["folderUri": try folder("old").absoluteString]
        try seed(old, ["entries": [row]])
        XCTAssertEqual(old.projects(limit: 5).count, 1)
        XCTAssertTrue(current.projects(limit: 5).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: current.database.path))
        for body: [String: Any] in [["entries": []], ["unknown": [row]], ["entries": "?" ]] {
            try seed(current, body)
            XCTAssertTrue(current.projects(limit: 5).isEmpty)
        }
        try seed(current, ["entries": [row]])
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: current.database.path)
        XCTAssertTrue(current.projects(limit: 5).isEmpty)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: current.database.path)
        try Data(repeating: 0xff, count: 31).write(to: current.database)
        XCTAssertTrue(current.projects(limit: 5).isEmpty)
    }

    func testFiltersDeduplicatesThenLimitsAndReverses() throws {
        let h = try source()
        let a = try folder("A/demo"), b = try folder("B/demo"), space = try folder("Design Lab")
        let workspace = root.appendingPathComponent("saved.code-workspace")
        try Data("{}".utf8).write(to: workspace)
        try FileManager.default.createDirectory(at: h.untitledWorkspaces, withIntermediateDirectories: true)
        let unsaved = h.untitledWorkspaces.appendingPathComponent("scratch.code-workspace")
        try Data("{}".utf8).write(to: unsaved)
        func ws(_ url: URL) -> [String: Any] { ["workspace": ["id": "fixture", "configPath": url.absoluteString]] }
        let rows: [Any] = [7, ["folderUri": a.absoluteString], ["folderUri": space.absoluteString],
                           ["folderUri": a.absoluteString], ["folderUri": "file://server/tmp"],
                           ["folderUri": b.absoluteString, "remoteAuthority": "ssh-remote+fixture"],
                           ["fileUri": a.absoluteString], ws(a), ws(unsaved), ["folderUri": workspace.absoluteString],
                           ["folderUri": root.appendingPathComponent("deleted").absoluteString],
                           ["folderUri": "vscode-remote://host/path"], ws(workspace), ["folderUri": b.absoluteString]]
        try seed(h, ["entries": rows])
        let before = try Data(contentsOf: h.database)
        XCTAssertEqual(h.projects(limit: 3).map(\.url.path), [workspace.path, space.path, a.path])
        let projects = h.projects(limit: 5)
        XCTAssertEqual(projects.map(\.url.path), [b.path, workspace.path, space.path, a.path])
        XCTAssertTrue(h.projects(limit: 0).isEmpty)
        XCTAssertEqual(try Data(contentsOf: h.database), before)
        try FileManager.default.removeItem(at: workspace)
        XCTAssertFalse(projects[1].isAvailable)
    }
}
