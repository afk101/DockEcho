import Foundation

extension UserDefaults {
    var fileTrayEnabled: Bool {
        object(forKey: FileTrayConstants.enabledKey) as? Bool ?? FileTrayConstants.enabledDefault
    }

    var fileTrayAvailable: Bool { fileTrayEnabled && !presentationProtected }

    var openFilesOnDrop: Bool {
        guard let saved = object(forKey: FileTrayConstants.openWithDropKey) else {
            return FileTrayConstants.openWithDropDefault
        }
        return saved as? Bool ?? false
    }
}

/// Keep only a reference. A new file at a vacated path must not silently become the drag source.
struct FileTrayItem: Equatable, Codable {
    let url: URL
    private let volume: UInt64
    private let file: UInt64

    init?(_ url: URL) {
        guard let attributes = FileDrop.localAttributes(of: url),
              let kind = attributes[.type] as? FileAttributeType, kind == .typeRegular || kind == .typeDirectory,
              let volume = attributes[.systemNumber] as? UInt64,
              let file = attributes[.systemFileNumber] as? UInt64 else { return nil }
        self.url = url.standardizedFileURL
        self.volume = volume
        self.file = file
    }

    var isAvailable: Bool { FileTrayItem(url) == self }

    /// 拖入和粘贴共用整批校验，不能只留下可识别的部分。
    static func batch(_ urls: [URL]) -> [FileTrayItem]? {
        let incoming = urls.compactMap(FileTrayItem.init)
        return !incoming.isEmpty && incoming.count == urls.count ? incoming : nil
    }

    // Compare the actual open object, not a second path lookup after opening it.
    func matches(_ info: stat) -> Bool {
        matches(device: info.st_dev, number: info.st_ino)
    }

    func matches(device: dev_t, number: ino_t) -> Bool {
        volume == UInt64(UInt32(bitPattern: device)) && file == number
    }
}

@MainActor
final class FileTrayStore: NSObject {
    private(set) var items: [FileTrayItem] = [] {
        didSet { NotificationCenter.default.post(name: FileTrayConstants.itemsChanged, object: self) }
    }

    /// Validate the complete batch before changing any existing selection.
    @discardableResult
    func add(_ urls: [URL]) -> Bool {
        guard let incoming = FileTrayItem.batch(urls) else { return false }
        addVerified(incoming)
        return true
    }

    /// A preview already matched the listed file to an open descriptor. Never resolve its URL again here.
    func addVerified(_ incoming: [FileTrayItem]) {
        var result = items
        var positions = Dictionary(uniqueKeysWithValues: items.enumerated().map { ($1.url.path, $0) })
        for item in incoming {
            if let index = positions[item.url.path] {
                result[index] = item
            } else {
                positions[item.url.path] = result.count
                result.append(item)
            }
        }
        if result != items { items = result }
    }

    func dragURLs(at rows: IndexSet) -> [URL]? {
        guard let last = rows.last, last < items.count else { return nil }
        let selected = rows.map { items[$0] }
        return selected.allSatisfy(\.isAvailable) ? selected.map(\.url) : nil
    }

    func remove(at rows: IndexSet) {
        items = items.enumerated().compactMap { rows.contains($0) ? nil : $1 }
    }

    func clear() { items = [] }
}
