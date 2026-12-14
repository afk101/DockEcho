import SwiftUI
import UniformTypeIdentifiers

/// This editor and the launch panel both display local resource names and full-path help.
struct LaunchGroupSettings: View {
    @AppStorage(LaunchGroupDefaults.enabledKey) private var enabled = LaunchGroupDefaults.enabled
    @AppStorage(LaunchGroupDock.enabledKey) private var dockEntry = false
    @AppStorage(LaunchGroupDock.targetKey) private var dockTarget = ""
    @ObservedObject var store: LaunchGroupStore
    var choose: (LaunchTarget.Kind) -> URL? = LaunchGroupSettings.chooseResource
    @State private var message: String?
    @State private var deleting: LaunchGroup?

    var body: some View {
        SettingsGroup(LaunchGroupDefaults.title) {
            SettingsToggle("启用项目启动组", detail: "从菜单栏或副本的访达右键菜单打开。切换组不会启动资源。",
                           isOn: $enabled)
            Divider()
            SettingsToggle(LaunchGroupDock.title, detail: "点击只显示面板，右键可换组。点“打开这组”才打开勾选的资源。",
                           isOn: $dockEntry)
                .disabled(!enabled || store.unreadable)
                .id(LaunchGroupDock.rowID)
                .accessibilityIdentifier(LaunchGroupDock.rowID)
            if enabled && dockEntry && !store.unreadable { dockPicker }
            if enabled {
                Divider()
                if store.unreadable {
                    note(LaunchGroupDefaults.damaged)
                } else {
                    groups
                    if let group = store.selected {
                        editor(group).id(group.id)
                    } else {
                        note("新建一个组，把同一项目需要的资源放在一起。")
                    }
                }
            }
        }
        .onChange(of: store.selected?.id) { _ in message = nil }
        .alert(item: $deleting) { group in
            Alert(title: Text("删除“\(group.name)”？"), message: Text("只移除这个启动组，不删除本机文件或应用。"),
                  primaryButton: .destructive(Text("删除")) { store.delete(group.id) },
                  secondaryButton: .cancel(Text("取消")))
        }
    }

    // Bind only the UUID. Changing the shortcut must not change the editor's current group.
    @ViewBuilder private var dockPicker: some View {
        let fixed = store.groups.first { $0.id.uuidString == dockTarget }
        let missing = !dockTarget.isEmpty && fixed == nil
        HStack {
            Text("点击时显示").fixedSize()
            Picker("点击时显示", selection: $dockTarget) {
                Text(LaunchGroupDock.follow).tag("")
                if missing { Text(LaunchGroupDock.missing).tag(dockTarget).disabled(true) }
                ForEach(store.groups) { group in
                    Text("指定：\(group.name)").tag(group.id.uuidString)
                }
            }
            .labelsHidden().lineLimit(1).truncationMode(.middle)
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .help(fixed?.name ?? (missing ? LaunchGroupDock.reminder : LaunchGroupDock.follow))
        }
        .settingsSearchTarget("launch-group-choice")
        .padding(.bottom, SettingsWindowLayout.rowSpacing)
        if missing { note(LaunchGroupDock.reminder) }
    }

    private var groups: some View {
        HStack {
            if let group = store.selected {
                LaunchGroupPicker(store: store, group: group)
                    .settingsSearchTarget("current-group")
            } else {
                Text("尚无启动组").foregroundStyle(.secondary)
                Spacer()
            }
            SettingsButton(title: "新建组", action: store.create).fixedSize()
        }
        .padding(.vertical, SettingsWindowLayout.rowSpacing)
    }

    @ViewBuilder private func editor(_ group: LaunchGroup) -> some View {
        HStack {
            Text("组名")
            GroupNameField(name: group.name) { name in
                message = store.rename(group.id, to: name) ? nil : "组名不能为空或重复，已保留原名称。"
            }
            .settingsSearchTarget("group-name")
            SettingsButton(title: "删除组…") { deleting = group }.fixedSize()
        }
        .padding(.bottom, SettingsWindowLayout.rowSpacing)
        Divider()
        HStack {
            Text("勾选随组打开的资源").foregroundStyle(.secondary).font(.callout)
            Spacer()
            AddResourceMenu { add($0, to: group.id) }.fixedSize()
                .settingsSearchTarget("group-resources")
        }.padding(.vertical, SettingsWindowLayout.rowSpacing)
        if let message { note(message) }
        if !group.entries.isEmpty { Divider() }
        LaunchGroupEntries(store: store, group: group) { item in
            if item.target.kind == .file || item.target.kind == .project {
                SettingsButton(title: "更换应用…", label: "更换打开 \(item.target.url.lastPathComponent) 的应用") {
                    changeApplication(item.id)
                }
            }
            SettingsButton(title: "移除", label: "移除 \(item.target.url.lastPathComponent)") {
                store.remove(item.id)
                message = nil
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            .padding(.bottom, SettingsWindowLayout.rowSpacing)
    }

    private func add(_ kind: LaunchTarget.Kind, to group: UUID) {
        message = nil
        let request = PresentationRequest(defaults: store.defaults)
        guard request.isCurrent, let url = choose(kind), request.isCurrent else { return }
        let needsApp = kind == .file || kind == .project
        let app = needsApp ? choose(.application) : nil
        guard request.isCurrent, !needsApp || app != nil else { return }
        do { try store.add(LaunchTarget(kind, url: url, openWith: app), to: group) }
        catch { message = error.localizedDescription }
    }

    private func changeApplication(_ id: UUID) {
        message = nil
        let request = PresentationRequest(defaults: store.defaults)
        guard request.isCurrent, let app = choose(.application), request.isCurrent else { return }
        do { try store.changeApplication(for: id, to: app) }
        catch { message = error.localizedDescription }
    }

    static func chooseResource(_ kind: LaunchTarget.Kind) -> URL? {
        let panel = NSOpenPanel()
        panel.resolvesAliases = false
        panel.canChooseDirectories = kind == .folder || kind == .project
        panel.canChooseFiles = kind != .folder
        panel.prompt = "选择"
        switch kind {
        case .application:
            panel.allowedContentTypes = [.applicationBundle]
            panel.message = "选择要使用的本机应用。只使用这份安装。"
        case .folder: panel.message = "选择要在访达中打开的目录。"
        case .file: panel.message = "选择本机文件，下一步选择打开它的应用。"
        case .project: panel.message = "选择项目目录、.code-workspace、Xcode 项目或工作区、Package.swift，再选择编辑器。"
        }
        return panel.runModal() == .OK ? panel.url : nil
    }
}

/// Build the four native commands eagerly. Keyboard and mouse invoke the same kind-specific action.
private struct AddResourceMenu: NSViewRepresentable {
    let add: (LaunchTarget.Kind) -> Void

    final class Coordinator: NSObject {
        var add: ((LaunchTarget.Kind) -> Void)?
        @objc func choose(_ sender: NSMenuItem) {
            if let kind = sender.representedObject as? LaunchTarget.Kind { add?(kind) }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: true)
        button.addItem(withTitle: "添加资源")
        for kind in LaunchTarget.Kind.allCases {
            let item = NSMenuItem(title: kind.title + "…", action: #selector(Coordinator.choose(_:)), keyEquivalent: "")
            item.target = context.coordinator
            item.representedObject = kind
            button.menu?.addItem(item)
        }
        return button
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) { context.coordinator.add = add }
}

struct GroupNameField: View {
    let name: String
    let save: (String) -> Void
    @State private var draft: String?

    var body: some View {
        TextField("组名", text: Binding(get: { draft ?? name }, set: { draft = $0 }),
                  onEditingChanged: { editing in if !editing { commit() } }, onCommit: commit)
            .textFieldStyle(.roundedBorder).onDisappear(perform: commit)
    }

    private func commit() {
        guard let draft else { return }
        save(draft)
        self.draft = nil
    }
}

/// Both surfaces select by UUID; the title is display-only, even when truncated.
struct LaunchGroupPicker: View {
    @ObservedObject var store: LaunchGroupStore
    let group: LaunchGroup

    var body: some View {
        Picker("当前启动组", selection: Binding(get: { group.id }, set: store.select)) {
            ForEach(store.groups) { item in Text(item.name).tag(item.id) }
        }
        .labelsHidden().lineLimit(1).truncationMode(.middle)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .help(group.name)
    }
}

struct LaunchGroupEntries<Actions: View>: View {
    @ObservedObject var store: LaunchGroupStore
    let group: LaunchGroup
    @ViewBuilder let actions: (LaunchGroup.Entry) -> Actions

    var body: some View {
        let names = ProjectTarget.menuTitles(for: group.entries.map {
            ProjectTarget(url: $0.target.url, isFolder: $0.target.url.hasDirectoryPath)
        })
        ForEach(group.entries) { item in
            if item.id != group.entries.first?.id { Divider() }
            HStack(spacing: SettingsWindowLayout.iconGap) {
                let target = item.target
                let title = names[target.url] ?? target.url.lastPathComponent
                LaunchCheck(label: "随组打开 \(title)", checked: item.checked) {
                    store.setChecked($0, for: item.id)
                }.fixedSize()
                VStack(alignment: .leading, spacing: SettingsWindowLayout.labelGap) {
                    Text(title).lineLimit(1).truncationMode(.middle)
                    Text(detail(target)).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                    if case .failed(let issue) = store.status[item.id] {
                        Label(issue.rawValue, systemImage: "exclamationmark.triangle")
                            .font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .help(target.kind == .application ? target.url.path : target.url.path + "\n" + target.application.url.path)
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                HStack { actions(item) }.fixedSize()
            }
            .padding(.vertical, SettingsWindowLayout.rowSpacing)
        }
    }

    private func detail(_ target: LaunchTarget) -> String {
        switch target.kind {
        case .folder: return target.kind.title
        case .application: return "应用 · " + target.url.deletingLastPathComponent().lastPathComponent
        case .project, .file:
            return target.kind.title + " · " + target.application.url.deletingPathExtension().lastPathComponent
        }
    }
}

private struct LaunchCheck: NSViewRepresentable {
    let label: String
    let checked: Bool
    let change: (Bool) -> Void

    final class Coordinator: NSObject {
        var change: ((Bool) -> Void)?
        @objc func toggle(_ sender: NSButton) { change?(sender.state == .on) }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSButton {
        NSButton(checkboxWithTitle: "", target: context.coordinator, action: #selector(Coordinator.toggle(_:)))
    }

    func updateNSView(_ button: NSButton, context: Context) {
        button.state = checked ? .on : .off
        button.setAccessibilityLabel(label)
        context.coordinator.change = change
    }
}
