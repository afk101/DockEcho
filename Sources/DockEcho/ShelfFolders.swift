import Foundation

/// A saved path is not permission to use whichever directory next occupies it.
struct ShelfFolder: Codable, Equatable, Identifiable {
    struct ID: Codable, Hashable {
        let volume: UUID
        let file: ino_t
        let birthSeconds: Int
        let birthNanos: Int
    }

    let url: URL
    let id: ID

    init(_ selection: URL) throws {
        guard FolderLocalIO.isLocal(selection) else { throw CocoaError(.fileReadUnsupportedScheme) }
        url = URL(fileURLWithPath: selection.path, isDirectory: true)
        id = try FolderLocation.shelfID(at: url)
    }

    var isCurrent: Bool { (try? ShelfFolder(url)) == self }

    func selected(in defaults: UserDefaults) -> Bool {
        guard let shelf = ShelfFolders.load(defaults), shelf.enabled else { return false }
        return shelf.folders.contains(self)
    }
}

/// One local catalog. Never put the paths in the portable preferences or diagnostics.
struct ShelfFolders: Codable, Equatable {
    var enabled = false
    var customOnly = false
    var folders: [ShelfFolder] = []

    var titles: [URL: String] {
        ProjectTarget.menuTitles(for: folders.map { ProjectTarget(url: $0.url, isFolder: true) })
    }

    private var valid: Bool {
        folders.count <= ShelfFolderDefaults.limit &&
            Set(folders.map(\.id)).count == folders.count &&
            Set(folders.map(\.url.path)).count == folders.count &&
            folders.allSatisfy {
                $0.url.path.hasPrefix("/") && !$0.url.path.utf8.contains(0) &&
                    !$0.url.pathComponents.contains("..") && $0.url == URL(fileURLWithPath: $0.url.path, isDirectory: true)
            }
    }

    static func load(_ defaults: UserDefaults) -> Self? {
        guard !defaults.presentationProtected else { return nil }
        guard let raw = defaults.object(forKey: ShelfFolderDefaults.key) else { return Self() }
        guard let data = raw as? Data, let value = try? PropertyListDecoder().decode(Self.self, from: data),
              value.valid else { return nil }
        return value
    }

    /// Reject stale editors (including a picker that finished after another change).
    func save(replacing previous: Self, in defaults: UserDefaults) -> Bool {
        guard valid, Self.load(defaults) == previous,
              let data = try? PropertyListEncoder().encode(self) else { return false }
        defaults.set(data, forKey: ShelfFolderDefaults.key)
        guard defaults.data(forKey: ShelfFolderDefaults.key) == data else { return false }
        NotificationCenter.default.post(name: ShelfFolderDefaults.changed, object: defaults)
        return true
    }
}
