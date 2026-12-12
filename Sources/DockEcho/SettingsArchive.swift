import Foundation

struct SettingsArchive: Codable {
    private typealias Format = TransferFormat
    let items: [PortableSetting]

    init(defaults: UserDefaults) {
        items = PortableSetting.snapshot(defaults)
    }

    init(from decoder: Decoder) throws {
        var file = try decoder.unkeyedContainer()
        guard try file.decode(String.self) == Format.signature else { throw TransferError.invalid }
        guard try file.decode(Int.self) == Format.version else { throw TransferError.version }
        items = try file.decode([PortableSetting].self)
        guard file.isAtEnd, !items.isEmpty else { throw TransferError.invalid }
        guard Set(items.map(\.id)).count == items.count else { throw TransferError.field }
    }

    func encode(to encoder: Encoder) throws {
        var file = encoder.unkeyedContainer()
        try file.encode(Format.signature)
        try file.encode(Format.version)
        try file.encode(items)
    }

    /// Reject links and special files before obtaining a read handle. Check the
    /// live byte count as well as the initial size: the file can grow mid-read.
    static func read(_ url: URL) throws -> Self {
        try FolderLocalIO.withoutDownloads {
            guard FolderLocalIO.isLocal(url) else { throw TransferError.local }
            let fd = open(url.path, O_EVTONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW_ANY)
            guard fd >= 0 else { throw TransferError.local }
            defer { close(fd) }
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
                  info.st_flags & UInt32(SF_DATALESS) == 0 else { throw TransferError.local }
            guard info.st_size <= Format.maximumBytes else { throw TransferError.oversized }
            let input = open(url.path, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW_ANY)
            guard input >= 0 else { throw TransferError.local }
            let file = FileHandle(fileDescriptor: input)
            defer { try? file.close() }
            var now = stat()
            guard fstat(input, &now) == 0, info.st_dev == now.st_dev, info.st_ino == now.st_ino
            else { throw TransferError.local }
            let data = try readLimited(file)
            guard data.count == info.st_size else { throw TransferError.invalid }
            do {
                return try JSONDecoder().decode(Self.self, from: data)
            } catch let error as TransferError {
                throw error
            } catch {
                throw TransferError.invalid
            }
        }
    }

    static func readLimited(_ file: FileHandle) throws -> Data {
        var data = Data()
        while true {
            try Task.checkCancellation()
            let limit = min(Format.chunkSize, Format.maximumBytes + 1 - data.count)
            guard let chunk = try file.read(upToCount: limit), !chunk.isEmpty else { return data }
            guard data.count + chunk.count <= Format.maximumBytes else { throw TransferError.oversized }
            data.append(chunk)
        }
    }

    func writeNew(_ url: URL) throws {
        let data = try JSONEncoder().encode(self)
        guard data.count <= Format.maximumBytes else { throw TransferError.oversized }
        try FolderLocalIO.withoutDownloads {
            guard FolderLocalIO.isLocal(url) else { throw TransferError.save }
            try Task.checkCancellation()
            let fd = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW_ANY, 0o600)
            guard fd >= 0 else { throw TransferError.save }
            let file = FileHandle(fileDescriptor: fd)
            defer { try? file.close() }
            try file.write(contentsOf: data)
            try file.synchronize()
        }
    }
}
