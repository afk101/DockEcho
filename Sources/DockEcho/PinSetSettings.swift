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
    @State private var importing: PinSetStore.SystemImport?
    @State private var created: String?

    var body: some View {
        SettingsGroup(PinSetDefaults.title) {
            SettingsToggle("启用固定工具集",
                           detail: "从菜单栏或副本的访达右键菜单切换全局工具集，也可在上方逐屏指定。"
                               + "右键副本上的自定义固定应用，选「\(PinOrderStyle.title)」拖动排序。",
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
                systemImport
                Divider()
                selection
                if let group = store.selected {
                    editor(group).id(group.id)
                } else {
                    note("全局跟随系统程序坞。新建工具集可单独安排副本的固定应用。")
                }
            }
        }
        .onChange(of: store.active?.id) { _ in deleting = nil; created = nil }
    }

    private var systemImport: some View {
        let detail = created.map { "已新建「\($0)」。在下方“全局”选中后可编辑。" }
            ?? "按原顺序复制固定应用，不切换工具集。"
        return SettingsRow("系统程序坞", detail: detail) {
            SettingsButton(title: PinSetDefaults.importTitle) {
                guard store.canSwitch, importing == nil else { return }
                deleting = nil
                importing = PinSetStore.SystemImport(store)
            }.fixedSize()
        }
        .sheet(item: $importing) { draft in
            SystemPinImportSheet(draft: draft) { created = $0 }
        }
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
        let repair = group.applications.firstIndex { store.missing.contains($0.application.identifier) }
        let generation = store.repairGeneration
        let request = PresentationRequest(defaults: store.defaults)
        SettingsRow("固定应用", detail: "按列表顺序排在访达之后。" + PinSetDefaults.separatorHint) {
            SettingsButton(title: "添加应用…") { add(to: group.id) }.fixedSize()
        }
        .background {
            if target == nil { SettingsSearchTarget(key: PinSetDefaults.separatorKey).disabled(true) }
            if repair == nil { SettingsSearchTarget(key: PinSetDefaults.repairKey).disabled(true) }
        }
        if group.applications.isEmpty {
            note("空组不显示其他固定应用。运行项仍按每块屏幕的设置显示。")
        }
        ForEach(Array(group.applications.enumerated()), id: \.element.application.identifier) { index, app in
            Divider()
            row(app, in: group, first: app == available.first, searchTarget: app == target, request: request) {
                SettingsButton(title: PinSetDefaults.repairTitle, label: "重新选择第 \(index + 1) 位的应用") {
                    guard request.isCurrent else { return }
                    let issue = store.reselect(at: index, in: group, generation: generation, choose: choose) {
                        confirm($0, at: index, in: group)
                    }
                    if let issue, request.isCurrent {
                        let alert = NSAlert()
                        alert.messageText = "未能修复固定应用"
                        alert.informativeText = issue.rawValue
                        alert.runModal()
                    }
                }
                .fixedSize()
                .environment(\.settingsSearchPage, nil)
                .background {
                    if index == repair { SettingsSearchTarget(key: PinSetDefaults.repairKey) }
                }
            }
        }
    }

    private func row(_ app: LaunchTarget, in group: PinSet, first: Bool, searchTarget: Bool,
                     request: PresentationRequest, repair: () -> some View) -> some View {
        let name = app.url.deletingPathExtension().lastPathComponent
        let missing = store.missing.contains(app.application.identifier)
        let checked = group.separatorBefore.contains(app.application.identifier)
        let label = "\(name)，\(PinSetDefaults.separatorTitle)"
        return VStack(alignment: .leading, spacing: SettingsWindowLayout.iconGap) {
            HStack {
                PinApplicationLabel(app: app, missing: missing)
                if missing { repair() }
            }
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

    private func add(to id: UUID) {
        let request = PresentationRequest(defaults: store.defaults)
        guard request.isCurrent, let app = choose(), request.isCurrent else { return }
        store.add(app, to: id)
    }

    private func confirm(_ candidate: LaunchTarget, at index: Int, in group: PinSet) -> Bool {
        let alert = NSAlert()
        alert.messageText = "修复第 \(index + 1) 位的固定应用？"
        alert.informativeText = "「\(group.name)」和使用这组的所有副本将同步更新。保留编号和分隔，不会打开应用。"
        let details = NSHostingView(rootView: VStack(alignment: .leading, spacing: SettingsWindowLayout.iconGap) {
            Text("应用标识：\(candidate.application.identifier)")
            installation(group.applications[index], title: "原路径")
            installation(candidate, title: "新路径")
        }
        .font(.callout)
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: SettingsWindowLayout.minimumGroupWidth, alignment: .leading))
        details.setFrameSize(details.fittingSize)
        alert.accessoryView = repairDetails(details)
        alert.addButton(withTitle: "确认修复")
        alert.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func repairDetails(_ details: NSView) -> NSView {
        guard details.frame.height > PinSetDefaults.repairDetailHeight else { return details }
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        let size = NSSize(width: details.frame.width, height: PinSetDefaults.repairDetailHeight)
        // 面板显示后滚动条样式可能变化。按占宽样式预留，避免挡住路径右端。
        scroll.setFrameSize(NSScrollView.frameSize(forContentSize: size, horizontalScrollerClass: nil,
            verticalScrollerClass: NSScroller.self, borderType: .noBorder, controlSize: .regular,
            scrollerStyle: .legacy))
        scroll.documentView = details
        return scroll
    }

    private func installation(_ app: LaunchTarget, title: String) -> some View {
        VStack(alignment: .leading, spacing: SettingsWindowLayout.labelGap) {
            Text(title + (app.executableFileNumber.map { " · 可执行文件编号 \($0)" } ?? ""))
                .foregroundStyle(.secondary)
            Text(app.url.path)
        }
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

struct PinApplicationLabel: View {
    let app: LaunchTarget
    let missing: Bool

    var body: some View {
        let name = app.url.deletingPathExtension().lastPathComponent
        let path = app.url.path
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
                Text(missing ? "\(name) · 已失效" : name).lineLimit(1).truncationMode(.middle)
                Text(path).font(.caption).foregroundStyle(.secondary)
                    .lineLimit(missing ? nil : 1).truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .help(path)
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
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
