import Foundation

enum TrayCopyIssue: String, Error {
    case source = "原件已移走或被替换，请重新拖入"
    case folder = "目录已移走或被替换，请重新添加"
    case regular = "只复制普通文件，不复制文件夹或链接"
    case directory = "请选择普通目录，不要选择文件或应用包"
    case link = "不支持链接或替身"
    case offline = "仅支持本机已下载的项目"
    case permission = "没有读取或写入权限"
    case full = "目标磁盘空间不足"
    case failure = "读写失败，请检查磁盘"
    case partial = "写入中断，副本可能不完整，请检查"
    case partialFull = "空间不足，副本可能不完整，请检查"
    case changed = "复制期间项目有变化，请检查副本"

    static func system(_ code: Int32, missing: Self = .failure) -> Self {
        switch code {
        case ENOENT, ENOTDIR, ESTALE: return missing
        case ELOOP: return .link
        case EPERM, EACCES, EROFS: return .permission
        case ENOSPC, EDQUOT: return .full
        default: return .failure
        }
    }
}

enum TrayCopyResult: Equatable {
    case copied, skipped, cancelled, failed(TrayCopyIssue)
}

/// The picker, batch preflight and final write use the same rules. Never enumerate a directory.
private enum TrayLocalItem {
    static func selected(_ url: URL, folder: Bool, shelf: ShelfFolder? = nil) throws -> FileTrayItem {
        try FolderLocalIO.withoutDownloads {
            let handle = try openChecked(url, folder: folder, shelf: shelf)
            defer { try? handle.close() }
            var info = stat()
            guard let item = FileTrayItem(url), fstat(handle.fileDescriptor, &info) == 0,
                  item.matches(info) else { throw folder ? TrayCopyIssue.folder : .source }
            return item
        }
    }

    static func openChecked(_ url: URL, folder: Bool, expected: FileTrayItem? = nil,
                            shelf: ShelfFolder? = nil) throws -> FileHandle {
        guard FolderLocalIO.isLocal(url) else { throw TrayCopyIssue.offline }
        let missing: TrayCopyIssue = folder ? .folder : .source
        let flags = O_CLOEXEC | O_NOFOLLOW_ANY | O_NONBLOCK
        let probe = open(url.path, flags | O_EVTONLY)
        guard probe >= 0 else { throw TrayCopyIssue.system(errno, missing: missing) }
        defer { close(probe) }
        let initial = try inspect(probe, folder: folder, expected: expected)
        let fresh = URL(fileURLWithPath: url.path, isDirectory: folder)
        guard let values = try? fresh.resourceValues(forKeys: [.volumeIsLocalKey, .isAliasFileKey,
            .isPackageKey, .ubiquitousItemDownloadingStatusKey]),
              FolderLocalFile.isResident(local: values.volumeIsLocal,
                ubiquitous: FileManager.default.isUbiquitousItem(at: fresh),
                status: values.ubiquitousItemDownloadingStatus) else { throw TrayCopyIssue.offline }
        guard values.isAliasFile == false else { throw TrayCopyIssue.link }
        if folder && values.isPackage != false { throw TrayCopyIssue.directory }
        let fd = open(url.path, flags | O_RDONLY | (folder ? O_DIRECTORY : 0))
        guard fd >= 0 else { throw TrayCopyIssue.system(errno, missing: missing) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        let actual = try inspect(fd, folder: folder, expected: expected)
        guard initial.st_dev == actual.st_dev, initial.st_ino == actual.st_ino else { throw missing }
        if let shelf {
            guard shelf.url == url, shelf.matches(directory: fd) else { throw TrayCopyIssue.folder }
            guard faccessat(fd, ".", W_OK | X_OK, 0) == 0 else { throw TrayCopyIssue.permission }
        }
        return handle
    }

    static func stillAtPath(_ item: FileTrayItem) -> Bool {
        guard FolderLocalIO.isLocal(item.url) else { return false }
        let probe = open(item.url.path, O_EVTONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW_ANY)
        guard probe >= 0 else { return false }
        defer { close(probe) }
        var info = stat()
        return fstat(probe, &info) == 0 && item.matches(info) && info.st_flags & UInt32(SF_DATALESS) == 0
    }

    private static func inspect(_ fd: Int32, folder: Bool, expected: FileTrayItem?) throws -> stat {
        var volume = statfs()
        var info = stat()
        guard fstatfs(fd, &volume) == 0,
              volume.f_flags & UInt32(MNT_LOCAL | MNT_AUTOMOUNTED) == UInt32(MNT_LOCAL),
              fstat(fd, &info) == 0, info.st_flags & UInt32(SF_DATALESS) == 0 else { throw TrayCopyIssue.offline }
        guard expected?.matches(info) != false else { throw folder ? TrayCopyIssue.folder : .source }
        if folder {
            guard info.st_mode & S_IFMT == S_IFDIR else { throw TrayCopyIssue.directory }
        } else {
            guard info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1 else { throw TrayCopyIssue.regular }
        }
        return info
    }
}

struct TrayCopyFolder: Codable, Equatable {
    let item: FileTrayItem
    var url: URL { item.url }

    init(_ selection: URL) throws {
        item = try TrayLocalItem.selected(selection, folder: true)
    }

    fileprivate init(shelf: ShelfFolder) throws {
        item = try TrayLocalItem.selected(shelf.url, folder: true, shelf: shelf)
    }
}

/// One immutable selection. It neither inserts files into the tray nor registers another destination there.
struct ShelfCopyDrop: Equatable {
    let sources: [FileTrayItem]
    let target: ShelfFolder
    let folder: TrayCopyFolder
    private let catalog: Data
    private let pins: Data?
    private let displayPreference: String
    private let display: Data?
    private let privacy: PreviewPrivacyRules

    init?(urls: [URL], target: ShelfFolder, displayKey: String, defaults: UserDefaults) {
        privacy = PreviewPrivacyRules(defaults)
        guard !privacy.blocksPreviews, !privacy.excludedDisplays.contains(displayKey),
              let catalog = defaults.data(forKey: ShelfFolderDefaults.key),
              let shelf = ShelfFolders.load(defaults), shelf.enabled, shelf.copyOnDrop, shelf.folders.contains(target),
              !urls.isEmpty, let folder = try? TrayCopyFolder(shelf: target),
              let sources = try? urls.map({ try TrayLocalItem.selected($0, folder: false) }),
              Set(sources.map(\.url.path)).count == sources.count else { return nil }
        self.catalog = catalog
        self.sources = sources
        self.target = target
        self.folder = folder
        pins = defaults.data(forKey: PinSetDefaults.key)
        displayPreference = DisplayPreferenceConstants.keyPrefix + displayKey
        display = defaults.data(forKey: displayPreference)
    }

    func permitted(in defaults: UserDefaults) -> Bool {
        privacy == PreviewPrivacyRules(defaults) && defaults.data(forKey: ShelfFolderDefaults.key) == catalog &&
            defaults.data(forKey: PinSetDefaults.key) == pins && defaults.data(forKey: displayPreference) == display
    }
}

struct TrayCopyJob: Equatable {
    let source: FileTrayItem
    let folder: TrayCopyFolder
    var shelf: ShelfFolder?
    typealias Publish = (Int32, Int32, String) throws -> TrayCopyResult

    /// Metadata and two open handles only. Never reserve a name or write during preflight.
    func preflight() -> TrayCopyIssue? {
        do { try withHandles { _, _ in () }; return nil }
        catch { return error as? TrayCopyIssue ?? .offline }
    }

    private func withHandles<T>(_ operation: (Int32, Int32) throws -> T) throws -> T {
        try FolderLocalIO.withoutDownloads {
            let file = try TrayLocalItem.openChecked(source.url, folder: false, expected: source)
            defer { try? file.close() }
            let directory = try TrayLocalItem.openChecked(folder.url, folder: true, expected: folder.item, shelf: shelf)
            defer { try? directory.close() }
            return try operation(file.fileDescriptor, directory.fileDescriptor)
        }
    }

    /// Both the source and the containing directory stay pinned across the system operation.
    func copy(allowed: () -> Bool = { true }, publish: Publish = Self.publish) -> TrayCopyResult {
        guard allowed() else { return .cancelled }
        do {
            return try withHandles { file, directory in
                let name = source.url.lastPathComponent
                guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.utf8.contains(0)
                else { throw TrayCopyIssue.regular }
                var before = stat()
                guard fstat(file, &before) == 0, source.matches(before),
                      TrayLocalItem.stillAtPath(source) else { throw TrayCopyIssue.source }
                guard TrayLocalItem.stillAtPath(folder.item) else { throw TrayCopyIssue.folder }
                guard allowed() else { return .cancelled }
                let result = try publish(file, directory, name)
                if result == .copied {
                    var after = stat()
                    guard fstat(file, &after) == 0, after.st_size == before.st_size,
                          after.st_ctimespec.tv_sec == before.st_ctimespec.tv_sec,
                          after.st_ctimespec.tv_nsec == before.st_ctimespec.tv_nsec,
                          TrayLocalItem.stillAtPath(source), TrayLocalItem.stillAtPath(folder.item) else { throw TrayCopyIssue.changed }
                }
                return result
            }
        } catch { return .failed(error as? TrayCopyIssue ?? .offline) }
    }

    /// O_EXCL decides the race, including a dangling symlink. Only write the new handle.
    /// Never unlink by name after an error: a third party could exchange that entry
    /// even after an identity check. Tell the user to check a possibly incomplete copy.
    static func publish(_ file: Int32, _ directory: Int32, _ name: String) throws -> TrayCopyResult {
        let fd = openat(directory, name, O_CREAT | O_EXCL | O_NOFOLLOW | O_WRONLY | O_CLOEXEC, S_IRUSR | S_IWUSR)
        guard fd >= 0 else {
            if errno == EEXIST { return .skipped }
            throw TrayCopyIssue.system(errno)
        }
        let written = fcopyfile(file, fd, nil, copyfile_flags_t(COPYFILE_DATA | COPYFILE_XATTR)) == 0 && fsync(fd) == 0
        let code = errno
        var original = stat(), created = stat(), current = stat()
        let sameEntry = fstat(file, &original) == 0 && fstat(fd, &created) == 0
            && created.st_size == original.st_size && fstatat(directory, name, &current, AT_SYMLINK_NOFOLLOW) == 0
            && created.st_dev == current.st_dev && created.st_ino == current.st_ino
        let closed = close(fd) == 0
        guard written && closed else {
            throw TrayCopyIssue.system(written ? errno : code) == .full ? TrayCopyIssue.partialFull : .partial
        }
        guard sameEntry else { throw TrayCopyIssue.changed }
        return .copied
    }
}
