import Foundation

/// Identity comes from the open directory, never from a displayed name. Directory modification
/// times may change between visits; a replacement must not inherit a selection or a route.
struct FolderEntry: Equatable {
    let url: URL
    fileprivate let volume: dev_t
    private let number: ino_t
    private let birthSeconds: Int
    private let birthNanos: Int

    fileprivate init(_ url: URL, _ info: stat) {
        self.url = url
        volume = info.st_dev
        number = info.st_ino
        birthSeconds = info.st_birthtimespec.tv_sec
        birthNanos = info.st_birthtimespec.tv_nsec
    }

    fileprivate var stillAtPath: Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 && info.st_flags & UInt32(SF_DATALESS) == 0 &&
            info.st_mode & S_IFMT == (url.hasDirectoryPath ? S_IFDIR : S_IFREG) &&
            (url.hasDirectoryPath || info.st_nlink == 1) && FolderEntry(url, info) == self
    }

    func matches(_ item: FileTrayItem) -> Bool {
        url == item.url && item.matches(device: volume, number: number)
    }

    /// A mount's device number can change after a restart. Store its persistent UUID instead.
    fileprivate func shelfID() throws -> ShelfFolder.ID {
        let fresh = URL(fileURLWithPath: url.path, isDirectory: true)
        guard let value = try fresh.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString,
              let uuid = UUID(uuidString: value) else { throw CocoaError(.fileReadUnknown) }
        return ShelfFolder.ID(volume: uuid, file: number, birthSeconds: birthSeconds, birthNanos: birthNanos)
    }
}

extension ShelfFolder {
    /// Compare the actual directory handle used by a copy, not another lookup of its path.
    func matches(directory: Int32) -> Bool {
        var info = stat()
        return fstat(directory, &info) == 0 && (try? FolderEntry(url, info).shelfID()) == id
    }
}

struct FolderLevel {
    let location: FolderLocation
    fileprivate let entries: [URL: FolderEntry]
    var allowsNavigation = true

    func entry(_ url: URL) -> FolderEntry? { allowsNavigation ? entries[url] : nil }

    func child(_ url: URL) -> FolderLocation? {
        guard let entry = entry(url), entry.url.hasDirectoryPath else { return nil }
        var result = location
        result.steps.append(entry)
        return result
    }

    /// Opening, revealing and dragging still use the original URL-based receivers, but
    /// in this mode validate the entire path and the listed object before handing it off.
    func available(_ url: URL) -> Bool {
        guard let entry = entries[url] else { return false }
        return (try? FolderLocalIO.withoutDownloads { try open(entry) }) != nil
    }

    private func open(_ entry: FolderEntry) throws -> FileHandle {
        let (_, parent) = try location.openDirectory()
        return try FolderLocation.openItem(entry.url, in: parent, expected: entry).0
    }

    // Adding a file does not require permission to descend into subfolders.
    func trayEntry(_ url: URL) -> FolderEntry? {
        location.ancestors != nil && !url.hasDirectoryPath ? entries[url] : nil
    }

    func verifiedTrayItem(_ url: URL) -> FileTrayItem? {
        guard let entry = trayEntry(url) else { return nil }
        return try? FolderLocalIO.withoutDownloads {
            let handle = try open(entry)
            var info = stat()
            guard fstat(handle.fileDescriptor, &info) == 0, info.st_nlink == 1,
                  let item = FileTrayItem(entry.url), item.matches(info) else { return nil }
            return item
        }
    }

    /// Close the gap between the worker and main queue. Check metadata only; never adopt a replacement.
    func stillLists(_ item: FileTrayItem, at url: URL) -> Bool {
        guard let ancestors = location.ancestors, let entry = trayEntry(url), entry.matches(item) else { return false }
        return (try? FolderLocalIO.withoutDownloads {
            FolderLocalIO.isLocal(url) && ancestors.allSatisfy(\.stillAtPath) &&
                location.steps.allSatisfy { $0.stillAtPath && access($0.url.path, R_OK | X_OK) == 0 } &&
                entry.stillAtPath && access(url.path, R_OK) == 0
        }) == true
    }
}

/// The only unbound path is the Dock's initial root. Each subsequent step must come from
/// the immediately preceding list. No arbitrary paths, "..", or string-prefix traversal.
struct FolderLocation: Equatable {
    private enum Issue: Error { case notFolder, unavailable }
    private let root: URL
    private let shelf: ShelfFolder?
    fileprivate var steps: [FolderEntry] = []
    fileprivate var ancestors: [FolderEntry]?
    var url: URL { steps.last?.url ?? root }

    init(root: URL, shelf: ShelfFolder? = nil, forTray: Bool = false) {
        self.root = root
        self.shelf = shelf
        ancestors = forTray ? [] : nil
    }

    static func shelfID(at url: URL) throws -> ShelfFolder.ID {
        try FolderLocalIO.withoutDownloads {
            let (_, entry) = try openItem(url, in: nil, expected: nil)
            return try entry.shelfID()
        }
    }

    /// An unbound request may acquire only its own root, never a different route.
    func accepts(_ result: Self) -> Bool {
        root == result.root && shelf == result.shelf &&
            (steps.isEmpty ? result.steps.count == 1 : steps == result.steps) && result.isCurrent
    }

    var isCurrent: Bool {
        guard !steps.isEmpty else { return false }
        return (try? FolderLocalIO.withoutDownloads { try openDirectory() }) != nil
    }

    func read(sortedBy sort: FolderSort, showHidden: Bool, previewFiles: Bool) throws -> FolderListing? {
        do {
            return try FolderLocalIO.withoutDownloads {
                try Task.checkCancellation()
                let (location, handle) = try openDirectory()
                let listing = try location.list(handle, sort, showHidden, previewFiles)
                try Task.checkCancellation()
                guard location.isCurrent else { throw Issue.unavailable }
                return listing
            }
        } catch Issue.notFolder where steps.isEmpty {
            return nil // Pinned documents and application bundles are not preview roots.
        }
    }

    fileprivate func openDirectory() throws -> (Self, FileHandle) {
        let url = URL(fileURLWithPath: root.path, isDirectory: true)
        guard FolderLocalIO.isLocal(root) else { throw Issue.unavailable }
        let (first, identity) = try Self.openItem(url, in: nil, expected: steps.first)
        if let shelf {
            guard shelf.url == url, try identity.shelfID() == shelf.id else { throw Issue.unavailable }
        }
        var bound = self
        if steps.isEmpty {
            bound.steps.append(identity)
            // A folder may be moved intact into a replacement parent above the hover root.
            if ancestors != nil { bound.ancestors = try Self.parents(of: url) }
        }
        var directory = first
        for step in steps.dropFirst() {
            try Task.checkCancellation()
            directory = try Self.openItem(step.url, in: directory, expected: step).0
        }
        return (bound, directory)
    }

    private static func parents(of root: URL) throws -> [FolderEntry] {
        var parent = root.deletingLastPathComponent()
        var entries = [FolderEntry]()
        while parent.path != "/" {
            var info = stat()
            guard lstat(parent.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { throw Issue.unavailable }
            entries.append(FolderEntry(parent, info))
            parent.deleteLastPathComponent()
        }
        return entries.reversed()
    }

    fileprivate static func openItem(_ url: URL, in parent: FileHandle?, expected: FolderEntry?) throws
        -> (FileHandle, FolderEntry) {
        guard FolderLocalIO.isLocal(url) else { throw Issue.unavailable }
        let folder = url.hasDirectoryPath
        let flags = O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW_ANY | (folder ? O_RDONLY | O_DIRECTORY : O_EVTONLY)
        let fd: Int32
        if let parent {
            fd = openat(parent.fileDescriptor, url.lastPathComponent, flags)
        } else {
            fd = open(url.path, flags)
        }
        if fd < 0, errno == ENOTDIR { throw Issue.notFolder }
        guard fd >= 0 else { throw Issue.unavailable }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat(), volume = statfs()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == (folder ? S_IFDIR : S_IFREG),
              info.st_flags & UInt32(SF_DATALESS) == 0, fstatfs(fd, &volume) == 0,
              volume.f_flags & UInt32(MNT_LOCAL | MNT_AUTOMOUNTED) == UInt32(MNT_LOCAL),
              !folder || faccessat(fd, ".", R_OK | X_OK, 0) == 0 else { throw Issue.unavailable }
        let actual = FolderEntry(url, info)
        guard expected == nil || expected == actual else { throw Issue.unavailable }
        let fresh = URL(fileURLWithPath: url.path, isDirectory: folder)
        let values = try fresh.resourceValues(forKeys: [.volumeIsLocalKey, .isReadableKey, .isAliasFileKey,
            .isPackageKey, .ubiquitousItemDownloadingStatusKey])
        guard values.isReadable == true, values.isAliasFile == false,
              FolderLocalFile.isResident(local: values.volumeIsLocal,
                  ubiquitous: FileManager.default.isUbiquitousItem(at: fresh),
                  status: values.ubiquitousItemDownloadingStatus) else { throw Issue.unavailable }
        if folder && values.isPackage != false { throw Issue.notFolder }
        return (handle, actual)
    }

    /// Enumerate exactly the verified descriptor. Reopening the same path here could list
    /// somebody else's directory if it was swapped after validation. Never open a child.
    private func list(_ handle: FileHandle, _ sort: FolderSort, _ showHidden: Bool, _ previewFiles: Bool) throws -> FolderListing {
        let copy = dup(handle.fileDescriptor)
        guard copy >= 0 else { throw Issue.unavailable }
        guard let stream = fdopendir(copy) else { close(copy); throw Issue.unavailable }
        defer { closedir(stream) }
        guard let excluded = FolderLocalIO.excludedMounts() else { throw Issue.unavailable }
        var rows: [FolderListing.Entry] = []
        var entries: [URL: FolderEntry] = [:]
        var files: [URL: FolderLocalFile] = [:]
        var keys: Set<URLResourceKey> = [.isPackageKey, .isAliasFileKey]
        if !showHidden { keys.insert(.isHiddenKey) }
        if sort == .added { keys.insert(.addedToDirectoryDateKey) }
        while true {
            try Task.checkCancellation()
            errno = 0
            guard let item = readdir(stream) else {
                if errno != 0 { throw Issue.unavailable }
                break
            }
            let length = Int(item.pointee.d_namlen)
            let name = withUnsafeBytes(of: &item.pointee.d_name) { String(bytes: $0.prefix(length), encoding: .utf8) }
            guard let name, !name.isEmpty, name != ".", name != "..", !name.contains("/"),
                  showHidden || !name.hasPrefix("."),
                  excluded.isEmpty || !excluded.contains(url.appendingPathComponent(name, isDirectory: true).path)
            else { continue }
            var info = stat()
            guard fstatat(copy, name, &info, AT_SYMLINK_NOFOLLOW) == 0, info.st_dev == steps.last?.volume,
                  info.st_ino == item.pointee.d_ino, info.st_flags & UInt32(SF_DATALESS) == 0,
                  info.st_mode & S_IFMT == S_IFDIR || info.st_mode & S_IFMT == S_IFREG else { continue }
            let directory = info.st_mode & S_IFMT == S_IFDIR
            let child = url.appendingPathComponent(name, isDirectory: directory)
            guard let values = try? child.resourceValues(forKeys: keys),
                  showHidden || values.isHidden != true else { continue }
            let date = FolderListing.date(for: sort, added: values.addedToDirectoryDate,
                created: Self.date(info.st_birthtimespec), modified: Self.date(info.st_mtimespec))
            rows.append((child, name, date))
            guard values.isAliasFile == false, !directory || values.isPackage == false else { continue }
            entries[child] = FolderEntry(child, info)
            if previewFiles { files[child] = FolderLocalFile(listed: child, attributes: info) }
        }
        return FolderListing(items: FolderListing.ordered(rows), previews: previewFiles ? files : nil,
                             level: FolderLevel(location: self, entries: entries))
    }

    private static func date(_ time: timespec) -> Date {
        Date(timeIntervalSince1970: Double(time.tv_sec) + Double(time.tv_nsec) / 1e9)
    }
}
