import Foundation

enum FolderListing {
    /// The Dock's "persistent-others" includes documents and packages. Only show a
    /// panel for folders. A missing or unreadable folder is different from an empty one.
    static func read(_ folder: URL, sortedBy sort: FolderSort, showHidden: Bool) throws -> [URL]? {
        guard folder.isFileURL else { return nil }
        let info = try folder.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        guard info.isDirectory == true, info.isPackage != true else { return nil }

        let keys: Set<URLResourceKey>
        switch sort {
        case .added: keys = [.addedToDirectoryDateKey, .creationDateKey]
        case .modified: keys = [.contentModificationDateKey]
        case .name: keys = []
        }
        let urls = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys),
                                                              options: showHidden ? [] : .skipsHiddenFiles)
        // Gather metadata once. Do not perform file access from the sort comparator.
        let entries = urls.map { url -> (url: URL, date: Date) in
            let values = keys.isEmpty ? nil : try? url.resourceValues(forKeys: keys)
            let date = values?.addedToDirectoryDate ?? values?.creationDate ?? values?.contentModificationDate
            return (url, date ?? .distantPast)
        }
        return entries.sorted {
            if $0.date != $1.date { return $0.date > $1.date }
            return $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent) == .orderedAscending
        }.map(\.url)
    }
}
