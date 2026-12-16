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

    static func menuTitles(for projects: [ProjectTarget]) -> [URL: String] {
        var titles = [URL: String]()
        for (name, group) in Dictionary(grouping: projects.map(\.url), by: \.lastPathComponent) {
            guard group.count > 1 else { titles[group[0]] = name; continue }
            // Use only as many parent components as the collision actually needs.
            var pending = group.map { (url: $0, parent: $0.deletingLastPathComponent().pathComponents) }
            var depth = 1
            while !pending.isEmpty {
                let peers = Dictionary(grouping: pending) { $0.parent.suffix(depth) }
                pending.removeAll { project in
                    let suffix = project.parent.suffix(depth)
                    guard peers[suffix]?.count == 1 || depth >= project.parent.count else { return false }
                    titles[project.url] = name + " — " + NSString.path(withComponents: Array(suffix))
                    return true
                }
                depth += 1
            }
        }
        return titles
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

    let application: ApplicationTarget

    init?(app: DockItem, defaults: UserDefaults = .standard) {
        guard ProjectMenuPreference.supportedIDs.contains(app.id),
              let application = ApplicationTarget(app) else { return nil }
        self.app = app
        self.defaults = defaults
        self.application = application
    }

    // Bundle(url:) can cache an identity across updates. Re-read the clicked bundle before delivery.
    var applicationAvailable: Bool { application == ApplicationTarget(app) }

    var offersNewWindow: Bool {
        app.id == VSCodeHistoryLayout.bundleID &&
            (defaults.object(forKey: ProjectQuickPickDefaults.newWindow) as? Bool ?? ProjectQuickPickDefaults.newWindowByDefault)
    }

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
            guard let version = application.version, let code = VSCodeHistory(app: app.url, version: version, home: history.home) else { return [] }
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
