import Foundation
import SQLite3

struct VSCodeProject {
    let url: URL
    let isFolder: Bool

    func menuTitle(among projects: [VSCodeProject]) -> String {
        let name = url.lastPathComponent
        let peers = projects.filter { $0.url != url && $0.url.lastPathComponent == name }
        guard !peers.isEmpty else { return name }
        let parent = url.deletingLastPathComponent().pathComponents
        // Use only as many parent components as the collision actually needs.
        for depth in 1...max(1, parent.count) {
            let suffix = parent.suffix(depth)
            if peers.allSatisfy({ $0.url.deletingLastPathComponent().pathComponents.suffix(depth) != suffix }) {
                return name + " — " + NSString.path(withComponents: Array(suffix))
            }
        }
        return name + " — " + url.deletingLastPathComponent().path
    }

    var isAvailable: Bool {
        var directory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &directory),
              directory.boolValue == isFolder, FileManager.default.isReadableFile(atPath: url.path) else { return false }
        if isFolder { return FileManager.default.isExecutableFile(atPath: url.path) }
        return (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
    }
}

struct VSCodeHistory {
    let database: URL
    let untitledWorkspaces: URL

    // Select the source from the clicked application's version, never by trying
    // another DB if its current authoritative one is missing, unreadable or empty.
    init?(app: URL, version: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        let parts = version.components(separatedBy: ".")
        guard parts.count == 3, parts[0] == "1", let minor = Int(parts[1]),
              Int(parts[2]) != nil else { return nil }
        let portable = app.deletingLastPathComponent().appendingPathComponent(VSCodeHistoryLayout.portableDirectory)
        let isPortable: Bool
        do {
            guard try portable.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else { return nil }
            isPortable = true
        } catch let error as NSError {
            guard error.domain == NSCocoaErrorDomain, error.code == NSFileReadNoSuchFileError else { return nil }
            isPortable = false
        }

        let user = isPortable ? portable.appendingPathComponent("user-data")
                              : home.appendingPathComponent("Library/Application Support/Code")
        untitledWorkspaces = user.appendingPathComponent("Workspaces")
        switch minor {
        case VSCodeHistoryLayout.sharedMinors:
            let shared = isPortable ? portable.appendingPathComponent("shared-data")
                                    : home.appendingPathComponent(".vscode-shared")
            database = shared.appendingPathComponent(VSCodeHistoryLayout.sharedDatabase)
        case VSCodeHistoryLayout.legacyMinors:
            database = user.appendingPathComponent(VSCodeHistoryLayout.legacyDatabase)
        default:
            return nil
        }
    }

    func projects(limit: Int) -> [VSCodeProject] {
        guard limit > 0, let data = historyValue(),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let entries = root["entries"] as? [Any] else { return [] }
        var seen = Set<String>()
        var selected: [VSCodeProject] = []
        for case let entry as [String: Any] in entries {
            guard let project = project(from: entry), project.isAvailable,
                  seen.insert(project.url.resolvingSymlinksInPath().path).inserted else { continue }
            selected.append(project)
            if selected.count == limit { break }
        }
        return selected.reversed()
    }

    private func historyValue() -> Data? {
        // A read-only SQLite connection can still create WAL sidecars. VS Code's
        // verified layout uses a rollback journal; decline unknown journal modes.
        guard (try? database.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
              let file = try? FileHandle(forReadingFrom: database) else { return nil }
        defer { try? file.close() }
        guard let header = try? file.read(upToCount: 20), header.count == 20,
              header.suffix(2) == Data([1, 1]) else { return nil }
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(database.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return nil }
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        let sql = "SELECT value FROM ItemTable WHERE key = '\(VSCodeHistoryLayout.historyKey)'"
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK,
              sqlite3_step(statement) == SQLITE_ROW, let bytes = sqlite3_column_blob(statement, 0) else { return nil }
        return Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 0)))
    }

    private func project(from entry: [String: Any]) -> VSCodeProject? {
        guard entry["remoteAuthority"] == nil, entry["fileUri"] == nil else { return nil }
        let folder = entry["folderUri"] as? String
        let workspace = entry["workspace"] as? [String: Any]
        guard (entry["folderUri"] != nil) != (entry["workspace"] != nil),
              let raw = folder ?? workspace?["configPath"] as? String,
              let c = URLComponents(string: raw), c.scheme?.lowercased() == "file",
              c.host?.isEmpty != false || c.host?.lowercased() == "localhost",
              c.user == nil, c.password == nil, c.port == nil, c.query == nil, c.fragment == nil,
              !c.percentEncodedPath.lowercased().contains("%2f"),
              c.path.hasPrefix("/"), !c.path.utf8.contains(0) else { return nil }
        let url = URL(fileURLWithPath: c.path, isDirectory: folder != nil).standardizedFileURL
        if workspace != nil {
            guard let id = workspace?["id"] as? String, !id.isEmpty,
                  url.pathExtension.lowercased() == "code-workspace",
                  !url.resolvingSymlinksInPath().path.hasPrefix(untitledWorkspaces.resolvingSymlinksInPath().path + "/")
            else { return nil }
        }
        return VSCodeProject(url: url, isFolder: folder != nil)
    }
}
