import Foundation

/// 比较时同时核对原始顺序、地址与安装身份，不保存书签或其他 Dock 偏好。
struct SystemPinPreview: Equatable {
    struct Skipped: Identifiable, Equatable {
        let id: Int
        let name: String
        let reason: SystemPinSkip
    }

    private let source: [DockModel.Tile]
    let applications: [LaunchTarget]
    private(set) var skipped = [Skipped]()

    init(_ entries: [[String: Any]]) {
        source = entries.map(DockModel.Tile.init)
        var group = PinSet(name: PinSetDefaults.systemGroup)
        for (index, tile) in source.enumerated() {
            if let reason = Self.append(tile, to: &group) {
                let name = tile.url?.deletingPathExtension().lastPathComponent ?? tile.label ?? ""
                let label = reason == .finder ? "访达" : name.isEmpty ? "第 \(index + 1) 项" : name
                skipped.append(Skipped(id: index, name: label, reason: reason))
            }
        }
        applications = group.applications
    }

    private static func append(_ tile: DockModel.Tile, to group: inout PinSet) -> SystemPinSkip? {
        guard tile.type == nil || tile.type == "file-tile" else { return .notApp }
        guard let url = tile.url, url.isFileURL else { return .unavailable }
        if tile.identifier == TrashMenuConstants.finderID || url.path == TrashMenuConstants.finderURL.path {
            return .finder
        }
        guard url.pathExtension.lowercased() == "app" else { return .notApp }
        guard let app = try? LaunchTarget(.application, url: url),
              tile.identifier == nil || tile.identifier == app.application.identifier else { return .unavailable }
        guard !group.contains(app) else { return .duplicate }
        group.applications.append(app)
        return nil
    }
}
