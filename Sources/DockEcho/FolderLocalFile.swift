import Foundation

/// Never allow a placeholder to materialize during a synchronous metadata or data read.
/// The policy belongs to this thread only. Do not suspend or dispatch inside the body.
enum FolderLocalIO {
    static func withoutDownloads<T>(_ body: () throws -> T) throws -> T {
        let policy = IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES
        let previous = getiopolicy_np(policy, IOPOL_SCOPE_THREAD)
        guard previous >= 0,
              setiopolicy_np(policy, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF) == 0
        else { throw CocoaError(.fileReadNoPermission) }
        defer { setiopolicy_np(policy, IOPOL_SCOPE_THREAD, previous) }
        return try body()
    }

    // Consult the cached mount table before touching a path on a network or automounted volume.
    static func isLocal(_ url: URL) -> Bool {
        guard url.isFileURL, url.host?.isEmpty != false, url.user == nil, url.password == nil,
              url.port == nil, url.query == nil, url.fragment == nil, url.path.hasPrefix("/"),
              !url.path.utf8.contains(0), !url.pathComponents.contains("..") else { return false }
        guard let remote = excludedMounts() else { return false }
        return !remote.contains { url.path == $0 || url.path.hasPrefix($0 + "/") }
    }

    /// Also check immediate mount points before requesting metadata for a directory entry.
    static func excludedMounts() -> Set<String>? {
        var paths = Set<String>()
        var mounts: UnsafeMutablePointer<statfs>?
        let count = getmntinfo_r_np(&mounts, MNT_NOWAIT)
        guard count > 0, let mounts else { return nil }
        defer { free(mounts) }
        for index in 0..<Int(count) {
            var volume = mounts[index]
            guard volume.f_flags & UInt32(MNT_LOCAL | MNT_AUTOMOUNTED) != UInt32(MNT_LOCAL) else { continue }
            let path = withUnsafeBytes(of: &volume.f_mntonname) {
                String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
            }
            paths.insert(path)
        }
        return paths
    }
}

/// Same volume + file-number identity as FileTrayItem, with the version of the listed content.
/// Never re-resolve by name. Listing collects metadata only; only the selection gets a read handle.
struct FolderLocalFile {
    private typealias C = FolderFileLimits
    let url: URL
    private let listed: stat

    /// Called on the listing worker for children of an already checked local folder.
    /// The navigable list already obtained these attributes relative to its open directory.
    init?(listed url: URL, attributes: stat? = nil) {
        var info = attributes ?? stat()
        guard url.isFileURL, url.host?.isEmpty != false, !url.hasDirectoryPath,
              C.extensions.contains(url.pathExtension.lowercased()),
              attributes != nil || lstat(url.path, &info) == 0,
              info.st_mode & S_IFMT == S_IFREG,
              info.st_flags & UInt32(SF_DATALESS) == 0, info.st_size > 0, info.st_size <= C.maximumBytes
        else { return nil }
        self.url = url
        listed = info
    }

    private func matches(_ descriptor: Int32) -> Bool {
        var now = stat()
        return fstat(descriptor, &now) == 0 && now.st_flags & UInt32(SF_DATALESS) == 0 &&
            now.st_dev == listed.st_dev && now.st_ino == listed.st_ino &&
            now.st_size == listed.st_size && now.st_ctimespec.tv_sec == listed.st_ctimespec.tv_sec &&
            now.st_ctimespec.tv_nsec == listed.st_ctimespec.tv_nsec
    }

    static func isResident(local: Bool?, ubiquitous: Bool, status: URLUbiquitousItemDownloadingStatus?) -> Bool {
        guard local == true, status != .notDownloaded else { return false }
        return !ubiquitous || status == .current || status == .downloaded
    }

    private func available() -> Bool {
        guard FolderLocalIO.isLocal(url) else { return false }
        let probe = open(url.path, O_EVTONLY | O_CLOEXEC | O_NOFOLLOW_ANY | O_NONBLOCK)
        guard probe >= 0 else { return false }
        defer { close(probe) }
        guard matches(probe) else { return false }
        let fresh = URL(fileURLWithPath: url.path, isDirectory: false)
        guard let values = try? fresh.resourceValues(forKeys: [.volumeIsLocalKey, .isAliasFileKey,
            .ubiquitousItemDownloadingStatusKey]), values.isAliasFile == false else { return false }
        return Self.isResident(local: values.volumeIsLocal, ubiquitous: FileManager.default.isUbiquitousItem(at: fresh),
                               status: values.ubiquitousItemDownloadingStatus)
    }

    var isCurrent: Bool { (try? FolderLocalIO.withoutDownloads { available() }) == true }

    func read() throws -> Data {
        try FolderLocalIO.withoutDownloads {
            try Task.checkCancellation()
            guard available() else { throw CocoaError(.fileReadNoSuchFile) }
            let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW_ANY | O_NONBLOCK)
            guard fd >= 0 else { throw CocoaError(.fileReadNoPermission) }
            let file = FileHandle(fileDescriptor: fd)
            defer { try? file.close() }
            guard matches(fd), let data = try file.read(upToCount: Int(listed.st_size)),
                  data.count == listed.st_size, matches(fd), available() else { throw CocoaError(.fileReadCorruptFile) }
            return data
        }
    }
}
