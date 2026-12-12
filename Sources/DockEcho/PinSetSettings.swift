import SwiftUI

/// The display page already hides private names. Keep one editor for all displays.
@MainActor
struct PinSetSettings: View {
    @ObservedObject var store: PinSetStore
    var choose: () -> URL? = { LaunchGroupSettings.chooseResource(.application) }
    @State private var deleting: UUID?

    var body: some View {
        SettingsGroup(PinSetDefaults.title) {
            SettingsToggle("启用固定工具集", detail: "从菜单栏或右键点按副本中的访达切换。所有副本一起更新，不打开或退出应用。",
                           isOn: Binding(get: { store.enabled }, set: { store.setEnabled($0) }))
                .disabled(store.issue == .damaged)
            if let issue = store.issue {
                notice(issue.rawValue)
            }
            if store.canSwitch {
                Divider()
                selection
                if let group = store.selected {
                    editor(group).id(group.id)
                } else {
                    note("当前跟随系统程序坞。新建工具集可单独安排副本的固定应用。")
                }
            }
        }
        .onChange(of: store.active?.id) { _ in deleting = nil }
    }

    private var selection: some View {
        HStack {
            Text("当前")
            Picker("当前工具集", selection: Binding(get: { store.selected?.id }, set: { store.select($0) })) {
                Text(PinSetDefaults.system).tag(UUID?.none)
                ForEach(store.groups) { group in Text(group.name).tag(Optional(group.id)) }
            }
            .labelsHidden().lineLimit(1).truncationMode(.middle)
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .help(store.selected?.name ?? PinSetDefaults.system)
            SettingsButton(title: "新建工具集", action: store.create).fixedSize()
        }
        .padding(.vertical, SettingsWindowLayout.rowSpacing)
    }

    @ViewBuilder private func editor(_ group: PinSet) -> some View {
        HStack {
            Text("组名")
            GroupNameField(name: group.name) { store.rename(group.id, to: $0) }
            SettingsButton(title: "删除组…") { deleting = group.id }.fixedSize()
        }
        .padding(.bottom, SettingsWindowLayout.rowSpacing)
        if deleting == group.id {
            SettingsRow("删除当前工具集？", detail: "将切回跟随系统，不删除应用。") {
                HStack {
                    SettingsButton(title: "取消") { deleting = nil }
                    SettingsButton(title: "确认删除") { store.delete(group.id); deleting = nil }
                }.fixedSize()
            }
        }
        Divider()
        SettingsRow("固定应用", detail: "按列表顺序排在访达之后。") {
            SettingsButton(title: "添加应用…") { add(to: group.id) }.fixedSize()
        }
        if group.applications.isEmpty {
            note("空组不显示其他固定应用。运行项仍按每块屏幕的设置显示。")
        }
        ForEach(group.applications, id: \.application.identifier) { app in
            Divider()
            row(app, in: group)
        }
    }

    private func row(_ app: LaunchTarget, in group: PinSet) -> some View {
        let path = app.url.path
        let name = app.url.deletingPathExtension().lastPathComponent
        let missing = store.missing.contains(app.application.identifier)
        return HStack(spacing: SettingsWindowLayout.iconGap) {
            if missing {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.secondary)
                    .frame(width: SettingsWindowLayout.iconSize)
            } else {
                Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable()
                    .frame(width: SettingsWindowLayout.iconSize, height: SettingsWindowLayout.iconSize)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: SettingsWindowLayout.labelGap) {
                Text(name).lineLimit(1).truncationMode(.middle)
                Text(path).font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
                if missing {
                    Text("已失效。请移除后重新添加。").font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .help(path)
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            HStack {
                SettingsButton(title: "上移", label: "上移 \(name)") { store.move(app, in: group.id, up: true) }
                    .disabled(group.applications.first == app)
                SettingsButton(title: "下移", label: "下移 \(name)") { store.move(app, in: group.id, up: false) }
                    .disabled(group.applications.last == app)
                SettingsButton(title: "移除", label: "移除 \(name)") { store.remove(app, from: group.id) }
            }.fixedSize()
        }
        .padding(.vertical, SettingsWindowLayout.rowSpacing)
    }

    private func add(to id: UUID) {
        let request = PresentationRequest(defaults: store.defaults)
        guard request.isCurrent, let app = choose(), request.isCurrent else { return }
        store.add(app, to: id)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, SettingsWindowLayout.rowSpacing)
    }

    private func notice(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle")
            .font(.callout).foregroundStyle(.red)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, SettingsWindowLayout.rowSpacing)
    }
}
