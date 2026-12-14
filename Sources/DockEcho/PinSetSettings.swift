import SwiftUI

@MainActor
struct DisplayPinSetPicker: View {
    @ObservedObject var store: PinSetStore
    @Binding var profile: DisplayPreferences

    private var selection: Binding<UUID?> {
        Binding(get: { store.overrideGroup(for: profile)?.id }, set: { id in
            guard store.canSwitch, id == nil || store.groups.contains(where: { $0.id == id }) else { return }
            profile.pinSetID = id
        })
    }

    var body: some View {
        if store.canSwitch {
            Divider()
            SettingsRow(PinSetDefaults.displayTitle, detail: "指定后不随全局切换。") {
                Picker(PinSetDefaults.displayTitle, selection: selection) {
                    Text(PinSetDefaults.followGlobal).tag(UUID?.none)
                    ForEach(store.groups) { group in
                        // Existing catalogs may already contain a group named “跟随全局”.
                        Text(group.name == PinSetDefaults.followGlobal ? "指定：\(group.name)" : group.name)
                            .tag(Optional(group.id))
                    }
                }
                .labelsHidden().lineLimit(1).truncationMode(.middle)
                .frame(width: DisplayPreferenceConstants.controlWidth)
                .help(store.effective(for: profile)?.name ?? PinSetDefaults.system)
            }
        }
    }
}

/// The display page already hides private names. Keep one editor for all displays.
@MainActor
struct PinSetSettings: View {
    @ObservedObject var store: PinSetStore
    var choose: () -> URL? = { LaunchGroupSettings.chooseResource(.application) }
    @State private var deleting: UUID?

    var body: some View {
        SettingsGroup(PinSetDefaults.title) {
            SettingsToggle("启用固定工具集", detail: "从菜单栏或副本的访达右键菜单切换全局工具集。可在上方为每块屏幕单独指定。",
                           isOn: Binding(get: { store.enabled }, set: { store.setEnabled($0) }))
                .disabled(store.issue == .damaged)
            if let issue = store.issue {
                notice(issue.rawValue)
            }
            if store.canSwitch {
                Divider()
                CopyPinSettings().defaultAppStorage(store.defaults)
                Divider()
                CopyPinSwapSettings().defaultAppStorage(store.defaults)
                Divider()
                selection
                if let group = store.selected {
                    editor(group).id(group.id)
                } else {
                    note("全局跟随系统程序坞。新建工具集可单独安排副本的固定应用。")
                }
            }
        }
        .onChange(of: store.active?.id) { _ in deleting = nil }
    }

    private var selection: some View {
        HStack {
            Text("全局")
            Picker("全局工具集", selection: Binding(get: { store.selected?.id }, set: { store.select($0) })) {
                Text(PinSetDefaults.system).tag(UUID?.none)
                ForEach(store.groups) { group in Text(group.name).tag(Optional(group.id)) }
            }
            .labelsHidden().lineLimit(1).truncationMode(.middle)
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .help(store.selected?.name ?? PinSetDefaults.system)
            SettingsButton(title: "新建工具集", action: store.create).fixedSize()
        }
        .padding(.vertical, SettingsWindowLayout.rowSpacing)
        .settingsSearchTarget("global-pins")
    }

    @ViewBuilder private func editor(_ group: PinSet) -> some View {
        HStack {
            Text("组名")
            GroupNameField(name: group.name) { store.rename(group.id, to: $0) }
                .settingsSearchTarget("pin-name")
            SettingsButton(title: "删除组…") { deleting = group.id }.fixedSize()
        }
        .padding(.bottom, SettingsWindowLayout.rowSpacing)
        if deleting == group.id {
            SettingsRow("删除当前工具集？", detail: "全局切回跟随系统，指定本组的屏幕改为跟随全局。不删除应用。") {
                HStack {
                    SettingsButton(title: "取消") { deleting = nil }
                    SettingsButton(title: "确认删除") { store.delete(group.id); deleting = nil }
                }.fixedSize()
            }
        }
        Divider()
        let available = group.applications.filter { !store.missing.contains($0.application.identifier) }
        // 首项移回后仍保留原选择，也允许直接取消。搜索定位到第一个可操作的复选框。
        let target = available.first { $0 != available.first || group.separatorBefore.contains($0.application.identifier) }
        let request = PresentationRequest(defaults: store.defaults)
        SettingsRow("固定应用", detail: "按列表顺序排在访达之后。" + PinSetDefaults.separatorHint) {
            SettingsButton(title: "添加应用…") { add(to: group.id) }.fixedSize()
        }
        .background {
            if target == nil { SettingsSearchTarget(key: PinSetDefaults.separatorKey).disabled(true) }
        }
        if group.applications.isEmpty {
            note("空组不显示其他固定应用。运行项仍按每块屏幕的设置显示。")
        }
        ForEach(group.applications, id: \.application.identifier) { app in
            Divider()
            row(app, in: group, first: app == available.first, searchTarget: app == target, request: request)
        }
    }

    private func row(_ app: LaunchTarget, in group: PinSet, first: Bool, searchTarget: Bool,
                     request: PresentationRequest) -> some View {
        let path = app.url.path
        let name = app.url.deletingPathExtension().lastPathComponent
        let missing = store.missing.contains(app.application.identifier)
        let checked = group.separatorBefore.contains(app.application.identifier)
        let label = "\(name)，\(PinSetDefaults.separatorTitle)"
        return VStack(alignment: .leading, spacing: SettingsWindowLayout.iconGap) {
            application(name: name, path: path, missing: missing)
            HStack {
                SettingsButton(title: PinSetDefaults.separatorTitle, label: label, checked: checked) {
                    guard request.isCurrent else { return }
                    store.toggleSeparator(before: app, in: group)
                }
                .fixedSize()
                .accessibilityLabel(label)
                .environment(\.settingsSearchPage, nil)
                .background {
                    if searchTarget { SettingsSearchTarget(key: PinSetDefaults.separatorKey) }
                }
                .disabled(missing || (first && !checked))
                Spacer(minLength: SettingsWindowLayout.labelGap)
                HStack {
                    SettingsButton(title: "上移", label: "上移 \(name)") { store.move(app, in: group.id, up: true) }
                        .disabled(group.applications.first == app)
                    SettingsButton(title: "下移", label: "下移 \(name)") { store.move(app, in: group.id, up: false) }
                        .disabled(group.applications.last == app)
                    SettingsButton(title: "移除", label: "移除 \(name)") { store.remove(app, from: group.id) }
                }.fixedSize()
            }
        }
        .padding(.vertical, SettingsWindowLayout.rowSpacing)
    }

    private func application(name: String, path: String, missing: Bool) -> some View {
        HStack(spacing: SettingsWindowLayout.iconGap) {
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
        }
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

private struct CopyPinSettings: View {
    @AppStorage(CopyPinDefaults.enabled) private var enabled = false
    @AppStorage(CopyPinDefaults.includeRecent) private var includeRecent = false

    var body: some View {
        SettingsToggle(CopyPinDefaults.title, detail: "右键点副本中的运行应用，追加到本屏工具集末尾。共用这组的屏幕会同步。",
                       isOn: $enabled)
        Divider()
        SettingsToggle(CopyPinDefaults.recentTitle, detail: "也可固定副本中已退出的最近应用。", isOn: $includeRecent)
            .disabled(!enabled)
    }
}

private struct CopyPinSwapSettings: View {
    private typealias C = CopyPinSwapDefaults
    @AppStorage(C.enabled) private var enabled = false
    @AppStorage(C.wholeSet) private var wholeSet = false

    private var rangeDetail: String {
        let targets = wholeSet ? "可与组内任一有效应用交换。" : "可从任意位置换到前 \(C.firstSlots) 位。"
        return targets + "失效项保留编号，不能选。"
    }

    var body: some View {
        SettingsToggle(C.title, detail: "在副本上互换同组的两个固定应用。共用这组的屏幕会同步。", isOn: $enabled)
            .environment(\.settingsSearchPage, nil)
            .settingsSearchTarget(C.searchKey)
        Divider()
        SettingsRow(C.rangeTitle, detail: rangeDetail) {
            Picker(C.rangeTitle, selection: $wholeSet) {
                Text(C.firstLabel).tag(false)
                Text(C.allLabel).tag(true)
            }
            .labelsHidden().pickerStyle(.segmented)
            .fixedSize()
            .accessibilityLabel(C.rangeTitle)
        }
        .environment(\.settingsSearchPage, nil)
        .settingsSearchTarget(C.rangeKey)
        .disabled(!enabled)
    }
}
