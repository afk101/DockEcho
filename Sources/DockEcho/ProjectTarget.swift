import Foundation

struct ProjectTarget {
    let url: URL
    let isFolder: Bool

    var identity: String { url.resolvingSymlinksInPath().standardizedFileURL.path }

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

    init?(app: DockItem, defaults: UserDefaults = .standard) {
        guard app.kind == .app, ProjectMenuPreference.supportedIDs.contains(app.id),
              Bundle(url: app.url)?.bundleIdentifier == app.id else { return nil }
        self.app = app
        self.defaults = defaults
    }

    var canPin: Bool { defaults.bool(forKey: ProjectMenuPreference.pinningKey) }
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

    func recent(excluding pins: [ProjectTarget]) -> [ProjectTarget] {
        guard app.id == VSCodeHistoryLayout.bundleID else { return [] }
        let limit = defaults.vsCodeRecentProjectLimit
        guard limit > 0,
              let version = Bundle(url: app.url)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              let history = VSCodeHistory(app: app.url, version: version) else { return [] }
        let projects = history.projects(limit: limit + pins.count)
        guard !pins.isEmpty else { return projects }
        let paths = Set(pins.map(\.identity))
        return Array(projects.filter { !paths.contains($0.identity) }.suffix(limit))
    }
}
