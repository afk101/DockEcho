import Foundation

struct ProjectTarget {
    let url: URL
    let isFolder: Bool

    var identity: String { url.resolvingSymlinksInPath().standardizedFileURL.path }

    var currentFileID: NSObjectProtocol? {
        // Recreate the URL: resource values on the original may still describe a replaced target.
        let current = URL(fileURLWithPath: url.path, isDirectory: isFolder)
        return try? current.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
    }

    func menuTitle(among projects: [ProjectTarget]) -> String {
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

struct AppProjects {
    let app: DockItem
    let defaults: UserDefaults

    private let version: String?

    init?(app: DockItem, defaults: UserDefaults = .standard) {
        guard let info = Self.applicationInfo(app) else { return nil }
        self.app = app
        self.defaults = defaults
        version = info["CFBundleShortVersionString"] as? String
    }

    // Bundle(url:) can cache an identity across updates. Re-read the clicked bundle before delivery.
    private static func applicationInfo(_ app: DockItem) -> [String: Any]? {
        guard app.kind == .app, ProjectMenuPreference.supportedIDs.contains(app.id),
              app.url.isFileURL, app.url.host?.isEmpty != false, app.url.pathExtension.lowercased() == "app",
              let info = CFBundleCopyInfoDictionaryForURL(app.url as CFURL) as? [String: Any],
              info["CFBundlePackageType"] as? String == "APPL",
              info["CFBundleIdentifier"] as? String == app.id else { return nil }
        // The same ToDesktop identifier may also be used by a renamed product.
        if app.id == ProjectMenuPreference.cursorID,
           info["CFBundleName"] as? String != ProjectMenuPreference.cursorName { return nil }
        return info
    }

    var applicationAvailable: Bool { Self.applicationInfo(app) != nil }

    var canPin: Bool {
        defaults.object(forKey: ProjectMenuPreference.pinningKey) as? Bool ?? ProjectMenuPreference.pinningDefault
    }
    private var showsRecent: Bool {
        defaults.object(forKey: ProjectMenuPreference.recentPrefix + app.id) as? Bool
            ?? ProjectMenuPreference.recentDefault(for: app.id)
    }
    var isFinder: Bool { app.id == TrashMenuConstants.finderID }
    var isXcode: Bool { app.id == ProjectMenuPreference.xcodeID }
    private var pinsKey: String { ProjectMenuPreference.pinsPrefix + app.id }

    // Keep even temporarily unavailable paths in the removal menu.
    var pinned: [ProjectTarget] {
        guard canPin else { return [] }
        var seen = Set<String>()
        return (defaults.stringArray(forKey: pinsKey) ?? []).compactMap { path in
            guard path.hasPrefix("/"), !path.utf8.contains(0),
                  let project = target(for: URL(fileURLWithPath: path)),
                  seen.insert(project.identity).inserted else { return nil }
            return project
        }
    }

    func pin(_ url: URL) -> Bool {
        guard canPin, let target = target(for: url), target.isAvailable else { return false }
        let existing = pinned
        let identity = target.identity
        if !existing.contains(where: { $0.identity == identity }) {
            defaults.set((existing + [target]).map(\.url.path), forKey: pinsKey)
        }
        return true
    }

    func unpin(_ project: ProjectTarget) {
        guard canPin else { return }
        defaults.set(pinned.map(\.url.path).filter { $0 != project.url.path }, forKey: pinsKey)
    }

    private func target(for url: URL) -> ProjectTarget? {
        guard url.isFileURL, url.host?.isEmpty != false, url.user == nil, url.password == nil,
              url.port == nil, url.query == nil, url.fragment == nil, url.path.hasPrefix("/"),
              !url.path.utf8.contains(0) else { return nil }
        // Infer the expected kind from the app, not just the file that currently occupies a saved path.
        let ext = url.pathExtension.lowercased()
        let folder: Bool
        if isXcode {
            folder = ProjectMenuPreference.xcodeExtensions.contains(ext)
            guard folder || url.lastPathComponent == ProjectMenuPreference.packageManifest else { return nil }
        } else {
            folder = isFinder || ext != ProjectMenuPreference.workspaceExtension || url.hasDirectoryPath
        }
        let local = URL(fileURLWithPath: url.path, isDirectory: folder).standardizedFileURL
        return ProjectTarget(url: local, isFolder: folder)
    }

    func recent(excluding pins: [ProjectTarget], history: ProjectHistory = .current) -> [ProjectTarget] {
        let limit = defaults.vsCodeRecentProjectLimit
        guard limit > 0, showsRecent else { return [] }
        var seen = Set(pins.map(\.identity))
        if app.id == VSCodeHistoryLayout.bundleID {
            guard let version, let code = VSCodeHistory(app: app.url, version: version, home: history.home) else { return [] }
            return code.projects(limit: limit, excluding: seen)
        }

        var selected: [ProjectTarget] = []
        for bookmark in history.bookmarks(for: app.id) {
            guard let url = ProjectHistory.resolve(bookmark), let project = target(for: url),
                  project.isAvailable, seen.insert(project.identity).inserted else { continue }
            selected.append(project)
            if selected.count == limit { break }
        }
        return selected.reversed()
    }
}
