import AppKit

enum FileDrop {
    // Never negotiate a move when opening files. A source may delete its originals after a move.
    static func operation(for mask: NSDragOperation, pasteboard: NSPasteboard) -> NSDragOperation {
        guard pasteboard.canReadObject(forClasses: [NSURL.self], options: FileTrayConstants.fileOptions)
        else { return [] }
        if mask.contains(.copy) { return .copy }
        return mask.intersection(.generic)
    }

    static func urls(from pasteboard: NSPasteboard) -> [URL]? {
        guard let urls = pasteboard.readObjects(forClasses: [NSURL.self],
                options: FileTrayConstants.fileOptions) as? [URL],
              !urls.isEmpty, urls.count == pasteboard.pasteboardItems?.count,
              urls.allSatisfy(\.isFileURL) else { return nil }
        return urls
    }
}
