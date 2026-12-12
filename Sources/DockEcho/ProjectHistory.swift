import Foundation

/// Sources for a single user. Finder exposes a preference, not an application document list.
struct ProjectHistory {
    let home: URL
    let systemMajor: Int
    let preference: (_ key: String, _ domain: String) -> [Any]?

    static let current = ProjectHistory(home: FileManager.default.homeDirectoryForCurrentUser,
                                        systemMajor: ProcessInfo.processInfo.operatingSystemVersion.majorVersion) { key, domain in
        CFPreferencesCopyValue(key as CFString, domain as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [Any]
    }

    func bookmarks(for id: String) -> [Data] {
        switch id {
        case TrashMenuConstants.finderID:
            let folders = preference(ProjectBookmarkLayout.finderFolders, id) ?? []
            return folders.compactMap { ($0 as? [String: Any])?[ProjectBookmarkLayout.finderBookmark] as? Data }
        case ProjectMenuPreference.xcodeID, ProjectMenuPreference.cursorID:
            return documents(for: id).compactMap { ($0 as? [String: Any])?[ProjectBookmarkLayout.bookmark] as? Data }
        default:
            return []
        }
    }

    private func documents(for id: String) -> [Any] {
        guard let suffix = ProjectBookmarkLayout.archiveExtension(systemMajor: systemMajor) else { return [] }
        let file = home.appendingPathComponent(ProjectBookmarkLayout.documents, isDirectory: true)
            .appendingPathComponent(id.lowercased() + "." + suffix, isDirectory: false)
        guard let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              info.isRegularFile == true, info.isSymbolicLink == false,
              let size = info.fileSize, size > 0, size <= ProjectBookmarkLayout.maxArchiveBytes,
              let data = try? Data(contentsOf: file), data.count == size,
              let archive = try? NSKeyedUnarchiver(forReadingFrom: data) else { return [] }
        // Fail closed on unknown classes or layouts; don't unarchive arbitrary objects or scan for URLs.
        archive.requiresSecureCoding = true
        archive.decodingFailurePolicy = .setErrorAndReturn
        defer { archive.finishDecoding() }
        let allowed: [AnyClass] = [NSDictionary.self, NSArray.self, NSString.self, NSNumber.self,
                                   NSData.self, NSDate.self, NSUUID.self, NSNull.self]
        guard let list = archive.decodeObject(of: allowed, forKey: NSKeyedArchiveRootObjectKey) as? [String: Any],
              archive.error == nil, let items = list[ProjectBookmarkLayout.items] as? [Any] else { return [] }
        return items
    }

    static func resolve(_ bookmark: Data) -> URL? {
        var stale = false
        let options: URL.BookmarkResolutionOptions = [.withoutUI, .withoutMounting, .withoutImplicitStartAccessing]
        guard let url = try? URL(resolvingBookmarkData: bookmark, options: options, relativeTo: nil,
                                 bookmarkDataIsStale: &stale),
              !stale, url.isFileURL, url.host?.isEmpty != false,
              (try? url.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal) == true else { return nil }
        return url
    }
}
