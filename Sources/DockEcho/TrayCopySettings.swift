import SwiftUI

extension UserDefaults {
    var trayCopyEnabled: Bool {
        object(forKey: TrayCopyDefaults.enabledKey) as? Bool ?? TrayCopyDefaults.enabled
    }

    var canCopyFromTray: Bool { fileTrayAvailable && trayCopyEnabled }

    // Missing means first use. Do not silently overwrite an unreadable catalog.
    var trayCopyFolders: [TrayCopyFolder]? {
        guard let value = object(forKey: TrayCopyDefaults.foldersKey) else { return [] }
        guard let data = value as? Data,
              let folders = try? PropertyListDecoder().decode([TrayCopyFolder].self, from: data),
              Set(folders.map(\.url.path)).count == folders.count else { return nil }
        return folders
    }
}

enum TrayCopyLabels {
    static func path(_ url: URL) -> String {
        let components = url.pathComponents
        if components.count <= TrayCopyDefaults.visibleComponents + 1 { return url.path }
        return "…/" + components.suffix(TrayCopyDefaults.visibleComponents).joined(separator: "/")
    }
}

/// Keep the switch independent of the tray and of open-on-drop. No automatic destinations.
struct TrayCopySettings: View {
    let defaults: UserDefaults
    let choose: () -> [URL]
    @AppStorage(TrayCopyDefaults.enabledKey) private var enabled = TrayCopyDefaults.enabled
    @State private var checking = false
    @State private var message: String?
    @State private var folders: [TrayCopyFolder]?

    init(defaults: UserDefaults, choose: @escaping () -> [URL] = TrayCopySettings.chooseFolders) {
        self.defaults = defaults
        self.choose = choose
        _folders = State(initialValue: defaults.presentationProtected ? nil : defaults.trayCopyFolders)
    }

    var body: some View {
        SettingsGroup(TrayCopyDefaults.title) {
            SettingsToggle("在暂存中显示“复制到…”",
                           detail: "先开启文件暂存。选中文件后，可一次复制到多个目录。原件保留，同名跳过。",
                           isOn: $enabled)
            if enabled {
                Divider()
                if let folders {
                    SettingsRow("常用目录", detail: "只保存你选的本机目录。移除不会删除文件。") {
                        SettingsButton(title: checking ? "检查中…" : "添加目录…") { add(to: folders) }
                            .fixedSize().disabled(checking)
                    }
                    if let message { note(message) }
                    directoryRows(folders)
                } else {
                    note(TrayCopyDefaults.damaged)
                }
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true).padding(.vertical, SettingsWindowLayout.iconGap)
    }

    private func directoryRows(_ folders: [TrayCopyFolder]) -> some View {
        let titles = ProjectTarget.menuTitles(for: folders.map { ProjectTarget(url: $0.url, isFolder: true) })
        return ForEach(folders, id: \.url) { folder in
            let title = titles[folder.url] ?? folder.url.lastPathComponent
            Divider()
            HStack(spacing: SettingsWindowLayout.iconGap) {
                Image(systemName: "folder").foregroundStyle(.secondary).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: SettingsWindowLayout.labelGap) {
                    Text(title).lineLimit(1).truncationMode(.middle)
                    Text(TrayCopyLabels.path(folder.url)).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                .help(folder.url.path).accessibilityHint(folder.url.path)
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                SettingsButton(title: "移除", label: "移除 \(title)") {
                    save(folders.filter { $0 != folder })
                }.fixedSize().disabled(checking)
            }
            .padding(.vertical, SettingsWindowLayout.rowSpacing)
        }
    }

    private func save(_ updated: [TrayCopyFolder]) {
        guard !defaults.presentationProtected, defaults.trayCopyEnabled,
              defaults.trayCopyFolders == folders,
              let data = try? PropertyListEncoder().encode(updated) else { return }
        defaults.set(data, forKey: TrayCopyDefaults.foldersKey)
        folders = updated
        message = nil
    }

    private func add(to existing: [TrayCopyFolder]) {
        let request = PresentationRequest(defaults: defaults)
        guard request.isCurrent, !checking, defaults.trayCopyEnabled else { return }
        let urls = choose()
        guard request.isCurrent, !urls.isEmpty else { return }
        checking = true
        message = nil
        Task { @MainActor in
            defer { checking = false }
            do {
                let picked = try await Task.detached(priority: .userInitiated) {
                    try urls.map(TrayCopyFolder.init)
                }.value
                guard request.isCurrent, defaults.trayCopyEnabled else { return }
                var paths = Set(existing.map(\.url.path))
                let fresh = picked.filter { paths.insert($0.url.path).inserted }
                if fresh.isEmpty { message = "目录已在列表中。要更新位置，请先移除再添加。" }
                else { save(existing + fresh) }
            } catch {
                guard request.isCurrent else { return }
                message = (error as? TrayCopyIssue ?? .offline).rawValue + "。本次未添加目录。"
            }
        }
    }

    private static func chooseFolders() -> [URL] {
        let panel = NSOpenPanel()
        panel.resolvesAliases = false
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = false
        panel.allowsMultipleSelection = true
        panel.prompt = "添加"
        panel.message = "选择常用的本机目录。添加不会复制文件。"
        return panel.runModal() == .OK ? panel.urls : []
    }
}
