import SwiftUI

/// Native checkboxes keep these choices independent of the folder-preview switches below.
struct ShelfFolderSettings: View {
    typealias Choose = (@escaping ([URL]) -> Void) -> Void
    private typealias C = ShelfFolderDefaults
    private let defaults: UserDefaults
    private let choose: Choose
    @State private var shelf: ShelfFolders?
    @State private var request: PresentationRequest?
    @State private var unavailable = Set<ShelfFolder.ID>()
    @State private var message: String?

    init(defaults: UserDefaults, choose: @escaping Choose = ShelfFolderSettings.chooseFolders) {
        self.defaults = defaults
        self.choose = choose
        _shelf = State(initialValue: ShelfFolders.load(defaults))
    }

    var body: some View {
        SettingsGroup(C.title) {
            if let shelf {
                VStack(alignment: .leading, spacing: SettingsWindowLayout.labelGap) {
                    SettingsButton(title: C.enable, checked: shelf.enabled) {
                        request = nil
                        edit(shelf) { $0.enabled.toggle() }
                    }.fixedSize()
                    note("单击副本上的文件夹在访达中打开。打开下方的悬停浏览，还可直接查看内容。")
                }.padding(.vertical, SettingsWindowLayout.rowSpacing)
                if shelf.enabled {
                    Divider()
                    editor(shelf)
                }
                if let message { note(message).padding(.bottom, SettingsWindowLayout.rowSpacing) }
            } else {
                note("无法读取副本常用目录。已保留原设置。").padding(.vertical, SettingsWindowLayout.rowSpacing)
            }
        }
        .task(id: shelf) { await checkAvailability() }
        .onDisappear { request = nil }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func editor(_ shelf: ShelfFolders) -> some View {
        VStack(alignment: .leading, spacing: SettingsWindowLayout.labelGap) {
            SettingsButton(title: C.only, checked: shelf.customOnly) {
                edit(shelf) { $0.customOnly.toggle() }
            }.fixedSize().disabled(request != nil)
            note("默认把自选目录排在系统文件区前面，相同目录只显示一次。不改系统程序坞。")
        }.padding(.vertical, SettingsWindowLayout.rowSpacing)
        Divider()
        SettingsRow("自选目录（\(shelf.folders.count)/\(C.limit)）", detail: "移除不会删除原件。") {
            SettingsButton(title: C.add) { add(to: shelf) }.fixedSize()
                .disabled(request != nil || shelf.folders.count >= C.limit)
        }
        .settingsSearchTarget("shelf-add")
        let titles = shelf.titles
        ForEach(Array(shelf.folders.enumerated()), id: \.element.id) { index, folder in
            let title = titles[folder.url] ?? folder.url.lastPathComponent
            Divider()
            HStack(spacing: SettingsWindowLayout.iconGap) {
                Image(systemName: "folder").foregroundStyle(.secondary).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: SettingsWindowLayout.labelGap) {
                    Text(title).lineLimit(1).truncationMode(.middle)
                    Text(TrayCopyLabels.path(folder.url)).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                    if unavailable.contains(folder.id) {
                        Text("已失效，请重新添加").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .help(folder.url.path).accessibilityHint(folder.url.path)
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                HStack(spacing: SettingsWindowLayout.labelGap) {
                    SettingsButton(title: "上移", label: "上移 \(title)") {
                        move(in: shelf, from: index, to: index - 1)
                    }.disabled(index == 0)
                    SettingsButton(title: "下移", label: "下移 \(title)") {
                        move(in: shelf, from: index, to: index + 1)
                    }.disabled(index + 1 == shelf.folders.count)
                    SettingsButton(title: "移除", label: "移除 \(title)") {
                        edit(shelf) { $0.folders.remove(at: index) }
                    }
                }.fixedSize().disabled(request != nil)
            }.padding(.vertical, SettingsWindowLayout.rowSpacing)
        }
    }

    private func move(in previous: ShelfFolders, from index: Int, to target: Int) {
        guard previous.folders.indices.contains(target) else { return }
        edit(previous) { $0.folders.swapAt(index, target) }
    }

    private func edit(_ previous: ShelfFolders, _ change: (inout ShelfFolders) -> Void) {
        guard !defaults.presentationProtected, previous == shelf else { return }
        var updated = previous
        change(&updated)
        guard updated.save(replacing: previous, in: defaults) else {
            shelf = ShelfFolders.load(defaults)
            message = "未能保存，请核对当前列表后重试。"
            return
        }
        shelf = updated
        message = nil
    }

    private func checkAvailability() async {
        guard let shelf, shelf.enabled, !defaults.presentationProtected else { return }
        let missing = await Task.detached(priority: .utility) {
            Set(shelf.folders.filter { !$0.isCurrent }.map(\.id))
        }.value
        if !Task.isCancelled, !defaults.presentationProtected { unavailable = missing }
    }

    private func add(to previous: ShelfFolders) {
        let token = PresentationRequest(defaults: defaults)
        guard token.isCurrent, request == nil, previous == shelf, previous.enabled else { return }
        request = token
        message = nil
        choose { urls in
            guard request === token else { return }
            guard token.isCurrent, !urls.isEmpty else { request = nil; return }
            message = "正在检查目录…"
            Task { @MainActor in
                let picked = await Task.detached(priority: .userInitiated) { try? urls.map(ShelfFolder.init) }.value
                guard request === token else { return }
                request = nil
                guard token.isCurrent, previous == shelf else { message = nil; return }
                guard let picked else {
                    message = "本次未添加。请选择已下载、可读取的本机文件夹，不支持链接、替身或应用包。"
                    return
                }
                var paths = Set(previous.folders.map(\.url.path)), ids = Set(previous.folders.map(\.id))
                let fresh = picked.filter { paths.insert($0.url.path).inserted && ids.insert($0.id).inserted }
                guard !fresh.isEmpty else { message = "目录已在列表中。要更换原件，请先移除再添加。"; return }
                guard previous.folders.count + fresh.count <= C.limit else {
                    message = "最多添加 \(C.limit) 个自选目录。本次未添加，请减少选择。"
                    return
                }
                edit(previous) { $0.folders.append(contentsOf: fresh) }
            }
        }
    }

    private static func chooseFolders(_ finish: @escaping ([URL]) -> Void) {
        guard let window = NSApp.keyWindow else { finish([]); return }
        let panel = NSOpenPanel()
        panel.resolvesAliases = false
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = false
        panel.allowsMultipleSelection = true
        panel.prompt = "添加"
        panel.message = "选择要在程序坞副本上显示的本机文件夹。"
        panel.beginSheetModal(for: window) { result in finish(result == .OK ? panel.urls : []) }
    }
}
