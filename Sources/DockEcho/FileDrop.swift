import AppKit

/// Bind one user selection to the resolved installation, not just its bundle identifier.
struct ApplicationTarget: Equatable, Codable {
    let identifier: String
    let version: String?
    private let installation: FileTrayItem
    var url: URL { installation.url }

    init?(_ item: DockItem) {
        guard let info = AppLaunch.information(for: item),
              let installation = FileTrayItem(item.url.resolvingSymlinksInPath()) else { return nil }
        self.installation = installation
        identifier = item.id
        version = info["CFBundleShortVersionString"] as? String
    }

    typealias Submit = ([URL], URL, NSWorkspace.OpenConfiguration, @escaping (URL?, String?, Error?) -> Void) -> Void

    static let workspace: Submit = { files, app, config, reply in
        let completion: (NSRunningApplication?, Error?) -> Void = { running, error in
            reply(running?.bundleURL, running?.bundleIdentifier, error)
        }
        if files.isEmpty {
            NSWorkspace.shared.openApplication(at: app, configuration: config, completionHandler: completion)
        } else {
            NSWorkspace.shared.open(files, withApplicationAt: app, configuration: config, completionHandler: completion)
        }
    }

    func open(_ urls: [URL], submit: Submit = workspace, completion: @escaping (Error?) -> Void) {
        let config = NSWorkspace.OpenConfiguration()
        // Ask Launch Services for this installation only. Never retry via another handler.
        config.allowsRunningApplicationSubstitution = false
        config.promptsUserIfNeeded = false
        submit(urls, url, config) { actual, id, error in
            if let error { return completion(error) }
            guard id == identifier, let actual, actual.isFileURL, actual.host?.isEmpty != false,
                  FileTrayItem(actual.resolvingSymlinksInPath()) == installation else {
                return completion(CocoaError(.fileReadUnknown, userInfo: [
                    NSLocalizedDescriptionKey: FileTrayConstants.unconfirmedTarget
                ]))
            }
            completion(nil)
        }
    }
}

enum FileDrop {
    static func localAttributes(of url: URL) -> [FileAttributeKey: Any]? {
        guard url.isFileURL, url.host == nil || url.host == "" || url.host == "localhost" else { return nil }
        return try? FileManager.default.attributesOfItem(atPath: url.path)
    }

    // A drag is never confirmation to run a file. Refuse the whole batch if any
    // item is not a verified directory. Do not trust a URL's trailing slash.
    static func requiresRunConfirmation(appID: String, urls: @autoclosure () -> [URL]?) -> Bool {
        guard FileTrayConstants.directoryOnlyAppIDs.contains(appID.lowercased()) else { return false }
        guard let files = urls(), !files.isEmpty else { return true }
        return files.contains { localAttributes(of: $0)?[.type] as? FileAttributeType != .typeDirectory }
    }

    // Never negotiate a move when opening files. A source may delete its originals after a move.
    static func operation(for mask: NSDragOperation, pasteboard: NSPasteboard) -> NSDragOperation {
        guard pasteboard.canReadObject(forClasses: [NSURL.self], options: FileTrayConstants.fileOptions)
        else { return [] }
        return referenceOperation(for: mask)
    }

    /// 临时落点协商时只看操作和类型；不能向来源请求 URL。
    static func offersOnlyFiles(_ board: NSPasteboard) -> Bool {
        guard let items = board.pasteboardItems, !items.isEmpty else { return false }
        return items.allSatisfy { $0.types.contains(.fileURL) }
    }

    static func referenceOperation(for mask: NSDragOperation) -> NSDragOperation {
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
