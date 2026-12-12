import Foundation

enum FolderListing {
    static func date(for sort: FolderSort, added: Date?, created: Date?, modified: Date?) -> Date {
        switch sort {
        case .added: return added ?? created ?? modified ?? .distantPast
        case .modified: return modified ?? created ?? .distantPast
        case .name: return .distantPast
        }
    }

    /// The Dock's "persistent-others" includes documents and packages. Only show a
    /// panel for folders. A missing or unreadable folder is different from an empty one.
    static func read(_ folder: URL, sortedBy sort: FolderSort, showHidden: Bool) throws -> [URL]? {
        guard folder.isFileURL else { return nil }
        let info = try folder.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        guard info.isDirectory == true, info.isPackage != true else { return nil }

        let keys: Set<URLResourceKey>
        switch sort {
        case .added: keys = [.addedToDirectoryDateKey, .creationDateKey, .contentModificationDateKey]
        case .modified: keys = [.contentModificationDateKey, .creationDateKey]
        case .name: keys = []
        }
        try Task.checkCancellation()
        let urls = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys),
                                                              options: showHidden ? [] : .skipsHiddenFiles)
        // Gather metadata once. Do not perform file access from the sort comparator.
        let entries = try urls.map { url -> (url: URL, name: String, date: Date) in
            try Task.checkCancellation()
            let values = keys.isEmpty ? nil : try? url.resourceValues(forKeys: keys)
            let timestamp = date(for: sort, added: values?.addedToDirectoryDate, created: values?.creationDate,
                                 modified: values?.contentModificationDate)
            return (url, url.lastPathComponent, timestamp)
        }
        try Task.checkCancellation()
        return entries.sorted {
            if $0.date != $1.date { return $0.date > $1.date }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }.map(\.url)
    }
}

/// Recheck the directory before reusing a recent listing. In-place file edits need
/// not change the parent mtime, so even a matching snapshot expires quickly.
final class FolderListingLoader {
    typealias Read = (URL, FolderSort, Bool) throws -> [URL]?
    private let read: Read
    private let cache = NSCache<NSURL, Snapshot>()

    private final class Snapshot {
        let sort: FolderSort
        let showHidden: Bool
        let modified: Date
        let items: [URL]
        let expires = ProcessInfo.processInfo.systemUptime + FolderPreviewCache.lifetime

        init(_ sort: FolderSort, _ showHidden: Bool, _ modified: Date, _ items: [URL]) {
            self.sort = sort
            self.showHidden = showHidden
            self.modified = modified
            self.items = items
        }
    }

    init(read: @escaping Read = FolderListing.read) {
        self.read = read
        cache.countLimit = FolderPreviewCache.folders
    }

    /// Multiple volumes may be slow independently; never queue B behind a stalled A.
    func load(_ folder: URL, sortedBy sort: FolderSort, showHidden: Bool,
              completion: @escaping (Result<[URL]?, Error>) -> Void) -> Task<Void, Never> {
        Task.detached(priority: .userInitiated) {
            guard !Task.isCancelled else { return }
            let result = Result { try self.list(folder, sort, showHidden) }
            await MainActor.run {
                if !Task.isCancelled { completion(result) }
            }
        }
    }

    private func list(_ folder: URL, _ sort: FolderSort, _ showHidden: Bool) throws -> [URL]? {
        guard folder.isFileURL else { return nil }
        var url = folder
        url.removeAllCachedResourceValues()
        let info = try url.resourceValues(forKeys: [.contentModificationDateKey, .isReadableKey])
        try Task.checkCancellation()
        guard let modified = info.contentModificationDate, info.isReadable == true else {
            return try read(url, sort, showHidden)
        }
        if let saved = cache.object(forKey: url as NSURL), saved.sort == sort, saved.showHidden == showHidden,
           modified == saved.modified, ProcessInfo.processInfo.systemUptime < saved.expires {
            return saved.items
        }
        try Task.checkCancellation()
        let items = try read(url, sort, showHidden)
        try Task.checkCancellation()
        if let items, items.count <= FolderPreviewCache.maximumItems {
            cache.setObject(Snapshot(sort, showHidden, modified, items), forKey: url as NSURL)
        }
        return items
    }
}
