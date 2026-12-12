import Foundation

struct BrowserProfile {
    let name: String
    let directory: String
    let fileID: NSObjectProtocol

    func matches(_ other: BrowserProfile) -> Bool {
        name == other.name && directory == other.directory && fileID.isEqual(other.fileID)
    }
}

/// Read the stable browser's own index only. Never scan for profiles or infer an alternate data root.
struct BrowserProfiles {
    var support = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support", isDirectory: true)
    var managedDirectory: (String) -> Bool = {
        CFPreferencesAppValueIsForced(BrowserProfileLayout.directoryPolicy as CFString, $0 as CFString)
    }

    func read(for id: String) -> [BrowserProfile] {
        guard let parts = BrowserProfileLayout.components[id], !managedDirectory(id),
              AppLaunch.isLocalDirectory(support) else { return [] }
        var root = support
        for part in parts {
            root.appendPathComponent(part, isDirectory: true)
            guard AppLaunch.isLocalDirectory(root) else { return [] }
        }
        let state = root.appendingPathComponent(BrowserProfileLayout.stateFile, isDirectory: false)
        guard let entries = cache(at: state), entries.count <= BrowserProfileLayout.maxProfiles else { return [] }
        return entries.compactMap { key, entry in
            guard key.range(of: BrowserProfileLayout.directoryPattern, options: .regularExpression) != nil,
                  let row = entry as? [String: Any], row["remoteAuthority"] == nil, row["path"] == nil,
                  let raw = row["name"] as? String else { return nil }
            let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, name.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
            let url = root.appendingPathComponent(key, isDirectory: true)
            guard AppLaunch.isLocalDirectory(url),
                  let fileID = try? url.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
            else { return nil }
            return BrowserProfile(name: name, directory: key, fileID: fileID)
        }.sorted { $0.directory.localizedStandardCompare($1.directory) == .orderedAscending }
    }

    private func cache(at url: URL) -> [String: Any]? {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .volumeIsLocalKey, .fileSizeKey]
        let limit = BrowserProfileLayout.maxStateBytes
        guard let info = try? url.resourceValues(forKeys: keys),
              info.isRegularFile == true, info.isSymbolicLink == false, info.volumeIsLocal == true,
              let size = info.fileSize, size <= limit, let file = try? FileHandle(forReadingFrom: url)
        else { return nil }
        defer { try? file.close() }
        guard let data = try? file.read(upToCount: limit + 1), data.count == size,
              let state = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let profile = state["profile"] as? [String: Any] else { return nil }
        return profile["info_cache"] as? [String: Any]
    }
}
