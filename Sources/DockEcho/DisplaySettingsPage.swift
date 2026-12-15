import SwiftUI

struct DisplayChoice: Identifiable, Equatable {
    let id: String
    let name: String
    let frame: NSRect

    static func connected() -> [Self] {
        NSScreen.screens.map { Self(id: ScreenGeometry.displayKey($0), name: $0.localizedName, frame: $0.frame) }
    }

    /// Position and number are only for people to distinguish same-name screens, never storage keys.
    func label(in displays: [Self]) -> String {
        guard let primary = displays.first, let index = displays.firstIndex(of: self) else { return name }
        if index == 0 { return "1 · 主显示器" }
        let x = frame.midX - primary.frame.midX
        let y = frame.midY - primary.frame.midY
        let side = abs(x) >= abs(y) ? (x < 0 ? "左侧" : "右侧") : (y < 0 ? "下方" : "上方")
        return "\(index + 1) · \(side)"
    }
}

@MainActor
final class DisplaySettingsModel: ObservableObject {
    private let defaults: UserDefaults
    // 保留上次选择以显示只读项；只有 selected 仍在线时才允许编辑。
    struct Target {
        let display: DisplayChoice
        var canReconnect: Bool
    }
    private(set) var target: Target?
    private(set) var editID = UUID()
    @Published private(set) var shelfEditID = UUID() {
        didSet { discardPresets() }
    }
    @Published private(set) var candidate: ShelfPreset?
    @Published private(set) var undoShelf: DisplayShelf?
    @Published var editsDisplayShelf = false {
        didSet {
            if oldValue != editsDisplayShelf { shelfEditID = UUID() }
        }
    }
    @Published private(set) var displays: [DisplayChoice] = []
    @Published private(set) var selected: DisplayChoice?
    @Published private(set) var profile = DisplayPreferences()
    @Published private(set) var runningAppIssue: String?
    private var pendingRunningApp: PresentationRequest?
    @Published private var globalStyle: DockStyle {
        didSet {
            if !editsDisplayShelf, DisplayShelf(oldValue) != DisplayShelf(globalStyle) { discardPresets() }
        }
    }
    @Published var activeAppMark: ActiveAppMark {
        didSet {
            if activeAppMark != oldValue { activeAppMark.save(defaults: defaults) }
        }
    }
    @Published var runningAppMark: RunningAppMark {
        didSet {
            if runningAppMark != oldValue { runningAppMark.save(defaults: defaults) }
        }
    }
    @Published var hoverName: HoverNameMode {
        didSet {
            if hoverName != oldValue { hoverName.save(defaults: defaults) }
        }
    }

    init(defaults: UserDefaults, displays: [DisplayChoice], target: Target? = nil) {
        self.defaults = defaults
        self.target = target
        globalStyle = DockStyle.load(defaults: defaults)
        activeAppMark = ActiveAppMark.load(defaults: defaults)
        runningAppMark = RunningAppMark.load(defaults: defaults)
        hoverName = HoverNameMode.load(defaults: defaults)
        refresh(displays)
    }

    func refresh(_ displays: [DisplayChoice]) {
        // 两块屏共用同一个偏好键时，也不能凭顺序决定编辑哪一块。
        let groups = Dictionary(grouping: displays, by: \.id)
        self.displays = displays.filter { !$0.id.isEmpty && groups[$0.id]?.count == 1 }
        if let id = target?.display.id {
            // 一旦重复，即使之后只剩一个同键设备，也需重新确认。
            if let matches = groups[id], matches.count > 1 { target?.canReconnect = false }
            setSelection(target?.canReconnect == true ? groups[id]?.first : nil)
        } else {
            setSelection(self.displays.first)
        }
    }

    func select(_ display: DisplayChoice) {
        guard displays.contains(display), !defaults.presentationProtected else { return }
        setSelection(display)
    }

    private func setSelection(_ display: DisplayChoice?) {
        // 只换顺序或分辨率时保留原生控件和键盘焦点。
        if selected?.id != display?.id { endEditing() }
        if let display {
            // ScreenGeometry 在拿不到 UUID 时返回临时数字 ID。系统可能把它分配给另一块屏。
            target = Target(display: display, canReconnect: UUID(uuidString: display.id) != nil)
        }
        selected = display
        let latest = target.map { DisplayPreferences.load(for: $0.display.id, defaults: defaults) } ?? DisplayPreferences()
        if editsDisplayShelf, latest.shelf != profile.shelf { shelfEditID = UUID() }
        profile = latest
    }

    func endEditing() {
        // 断开又重连时 UUID 相同，但之前生成的绑定和应用选择请求已经失效。
        editID = UUID()
        shelfEditID = UUID()
        cancelRunningSelection()
    }

    func edit(_ display: DisplayChoice) -> Binding<DisplayPreferences> {
        Binding(get: { self.profile }, set: { [editID] value in
            // A control from a detached display must never write into the newly selected screen.
            guard self.editID == editID, self.selected?.id == display.id,
                  !self.defaults.presentationProtected, value != self.profile else { return }
            self.cancelRunningSelection()
            if self.profile.shelf?.isCustom != value.shelf?.isCustom { self.shelfEditID = UUID() }
            if self.editsDisplayShelf, self.profile.shelf != value.shelf { self.discardPresets() }
            self.profile = value
            value.save(for: display.id, defaults: self.defaults)
        })
    }

    func cancelRunningSelection() {
        pendingRunningApp = nil
        if runningAppIssue != nil { runningAppIssue = nil }
    }

    func addRunningExclusion(for display: DisplayChoice, using choose: RunningExclusionPicker.Choose) {
        let request = PresentationRequest(defaults: defaults)
        guard selected?.id == display.id, profile.hidesRunningApps, request.isCurrent else { return }
        pendingRunningApp = request
        runningAppIssue = nil
        choose { [weak self] url in
            // 即使换屏后又回到原屏，或演示保护已结束，也不能接受上一次选择。
            guard let self, self.pendingRunningApp === request else { return }
            self.pendingRunningApp = nil
            guard request.isCurrent, let url else { return }
            guard let id = RunningExclusionPicker.identifier(at: url) else {
                self.runningAppIssue = "请选择有效的本机应用。访达始终显示。"
                return
            }
            guard !self.profile.excludedRunningAppIDs.contains(id) else {
                self.runningAppIssue = "这个应用已在本屏名单中。"
                return
            }
            self.edit(display).excludedRunningAppIDs.wrappedValue.insert(id)
        }
    }

    var pickerStatus: (title: String, detail: String) {
        if let selected {
            return (selected.name, "\(Int(selected.frame.width)) × \(Int(selected.frame.height)) 点")
        }
        guard let target else { return ("未检测到显示器", "连接后可单独设置副本。") }
        return (DisplayPreferenceConstants.disconnected,
                target.canReconnect ? "请重新连接或选择在线显示器。" : "请手动选择在线显示器。")
    }

    var selectionHint: String? {
        guard selected == nil else { return nil }
        let status = pickerStatus
        return status.title + "。" + status.detail
    }

    /// 搜索和表单使用同一个前置条件；暂停期间仍显示本屏保存的选择。
    func delayPrerequisite(_ controller: DockController) -> (key: String, hint: String)? {
        if let selectionHint { return ("screen", selectionHint) }
        if controller.copiesHidden { return ("hide", "所有副本已暂时隐藏。请先恢复显示。") }
        if !profile.isEnabled { return ("enabled", "请先开启“在此屏幕显示副本”。") }
        if profile.hideOnOverlap { return ("overlap", "重叠时优先让位，不使用自动隐藏设置。") }
        if let selected, controller.sharesSystemDock(selected) {
            return (CopyStatus.searchKey, "与系统程序坞同屏时，暂不使用自定延迟。")
        }
        if !(profile.autohide ?? controller.settings.autohide) {
            return ("autohide", profile.autohide == nil ? "系统未开启自动隐藏。可在本屏单独开启。" : "请先开启本屏的自动隐藏。")
        }
        return nil
    }

    private var editGlobal: Binding<DockStyle> {
        Binding(get: { self.globalStyle }, set: { value in
            let old = self.globalStyle
            guard value != old else { return }
            self.globalStyle = value
            value.saveChanges(from: old, defaults: self.defaults)
        })
    }

    var appearance: DockAppearance { globalStyle.appearance }
    var editAppearance: Binding<DockAppearance> { editGlobal.appearance }
    var shelfMaterial: DockShelfMaterial {
        get { globalStyle.shelfMaterial }
        set { editGlobal.shelfMaterial.wrappedValue = newValue }
    }
    var shelfTint: DockShelfTint {
        get { globalStyle.shelfTint }
        set { editGlobal.shelfTint.wrappedValue = newValue }
    }
    var shelfBorder: DockShelfBorder {
        get { globalStyle.shelfBorder }
        set { editGlobal.shelfBorder.wrappedValue = newValue }
    }
    var shelfShadow: DockShelfShadow {
        get { globalStyle.shelfShadow }
        set { editGlobal.shelfShadow.wrappedValue = newValue }
    }

    var canCustomize: Bool { selected != nil && target?.canReconnect == true }

    var customShelf: Binding<Bool> {
        Binding(get: { self.profile.shelf?.isCustom == true }, set: { [shelfEditID] enabled in
            guard self.editsDisplayShelf, self.shelfEditID == shelfEditID, self.canCustomize,
                  let display = self.selected,
                  (self.profile.shelf?.isCustom == true) != enabled else { return }
            var shelf = self.profile.shelf ?? DisplayShelf(self.globalStyle)
            shelf.isCustom = enabled
            self.edit(display).shelf.wrappedValue = shelf
        })
    }

    /// 同一套控件只写它创建时的作用域。重新自定也不能复活上次的色井或滑块。
    var editShelf: Binding<DockStyle> {
        Binding(get: {
            self.editsDisplayShelf ? self.profile.resolvedStyle(self.globalStyle) : self.globalStyle
        }, set: { [shelfEditID] value in
            guard self.shelfEditID == shelfEditID, !self.defaults.presentationProtected else { return }
            if self.editsDisplayShelf {
                guard self.canCustomize, let display = self.selected, self.profile.shelf?.isCustom == true else { return }
                self.edit(display).shelf.wrappedValue = DisplayShelf(value)
            } else {
                self.editGlobal.wrappedValue = DisplayShelf(value).applying(to: self.globalStyle)
            }
        })
    }

    private func discardPresets() {
        if candidate != nil { candidate = nil }
        if undoShelf != nil { undoShelf = nil }
    }

    var canUsePresets: Bool {
        !defaults.presentationProtected && (!editsDisplayShelf || (canCustomize && profile.shelf?.isCustom == true))
    }

    var appliedPreset: ShelfPreset? {
        let shelf = DisplayShelf(editShelf.wrappedValue)
        return ShelfPreset.allCases.first { $0.shelf == shelf }
    }

    var presetChoice: Binding<ShelfPreset?> {
        Binding(get: { self.candidate ?? self.appliedPreset }, set: { [shelfEditID] choice in
            guard self.shelfEditID == shelfEditID, self.canUsePresets else { return }
            self.candidate = choice == self.appliedPreset ? nil : choice
        })
    }

    /// 按下按钮时重读当前作用域。只保留六项供撤销，不回放旧的整屏配置或窗口计数。
    private func replaceShelf(with shelf: DisplayShelf, for id: UUID, online: [DisplayChoice]) -> DisplayShelf? {
        guard id == shelfEditID, canUsePresets else { return nil }
        // 菜单跟踪期间，屏幕变化通知可能还没到。失去唯一匹配时不改选。
        if let selected, online.filter({ $0.id == selected.id }).count != 1 {
            refresh(online)
            return nil
        }
        let before = DisplayShelf(editShelf.wrappedValue)
        if let display = selected, editsDisplayShelf {
            let saved = DisplayPreferences.replaceShelf(before, with: shelf, for: display.id, defaults: defaults)
            profile = DisplayPreferences.load(for: display.id, defaults: defaults)
            guard saved, profile.shelf == shelf else { shelfEditID = UUID(); return nil }
            discardPresets()
        } else {
            globalStyle = DockStyle.load(defaults: defaults)
            guard DisplayShelf(globalStyle) == before else { return nil }
            editGlobal.wrappedValue = shelf.applying(to: globalStyle)
        }
        return before
    }

    func applyPreset(_ preset: ShelfPreset, for id: UUID, online: [DisplayChoice]) {
        guard candidate == preset, let before = replaceShelf(with: preset.shelf, for: id, online: online) else { return }
        undoShelf = before
    }

    func undoPreset(for id: UUID, online: [DisplayChoice]) {
        guard candidate == nil, let undoShelf else { return }
        _ = replaceShelf(with: undoShelf, for: id, online: online)
    }

    var usesDefaultAppearance: Bool {
        globalStyle == DockStyle() && activeAppMark == .dot && runningAppMark == .original && hoverName == .original
            && defaults.object(forKey: DockShelfShadow.key) == nil
    }

    func resetAppearance() {
        if !editsDisplayShelf { shelfEditID = UUID() }
        activeAppMark = .dot
        runningAppMark = .original
        hoverName = .original
        // 读不出的投影值不会触发样式差异，只有明确重置时才清除。
        if shelfShadow == .none { defaults.removeObject(forKey: DockShelfShadow.key) }
        editGlobal.wrappedValue = DockStyle()
    }
}

/// The settings host provides the title, margins and vertical scroll view.
@MainActor
struct DisplaySettingsPage: View {
    @ObservedObject private var controller: DockController
    @StateObject private var model: DisplaySettingsModel
    @FocusState private var presetFocused: Bool
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    private var reduceTransparency: Bool { systemReduceTransparency || controller.reduceTransparency }
    private let displays: () -> [DisplayChoice]
    private let chooseHiddenApp: RunningExclusionPicker.Choose

    init(controller: DockController, model: DisplaySettingsModel? = nil,
         displays: @escaping () -> [DisplayChoice] = DisplayChoice.connected,
         chooseHiddenApp: RunningExclusionPicker.Choose? = nil) {
        self.controller = controller
        self.displays = displays
        self.chooseHiddenApp = chooseHiddenApp ?? RunningExclusionPicker.choose
        _model = StateObject(wrappedValue: model ?? DisplaySettingsModel(defaults: controller.defaults, displays: displays()))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsWindowLayout.sectionGap) {
            shelfGroup(model.editShelf)
            globalGroup
            if let display = model.target?.display {
                let label = model.selected == nil ? DisplayPreferenceConstants.disconnected : display.label(in: model.displays)
                SettingsGroup("显示器（\(label)）") {
                    displayRows(display)
                        .disabled(model.selected == nil)
                        .id(model.editID)
                }
            }
            PinSetSettings(store: controller.panels.pinSets)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            model.refresh(displays())
        }
    }

    private var displayPicker: some View {
        let display = model.selected
        let status = model.pickerStatus
        let title = DisplayPreferenceConstants.displayPickerTitle
        let editID = model.editID
        let disabled = model.displays.isEmpty || (display != nil && model.displays.count == 1)
        return VStack(alignment: .leading, spacing: SettingsWindowLayout.labelGap) {
            HStack(spacing: SettingsWindowLayout.iconGap) {
                Text(status.title).fixedSize(horizontal: false, vertical: true)
                if display != nil {
                    Text(status.detail).font(.callout).foregroundStyle(.secondary).fixedSize()
                }
                Spacer(minLength: 0)
                Picker(title, selection: Binding(get: { display?.id }, set: { id in
                    guard model.editID == editID, let choice = model.displays.first(where: { $0.id == id }) else { return }
                    model.select(choice)
                })) {
                    if display == nil { Text(title).tag(String?.none).disabled(true) }
                    ForEach(model.displays) { choice in
                        Text(choice.label(in: model.displays)).tag(Optional(choice.id))
                    }
                }
                .labelsHidden()
                .accessibilityHint(model.selectionHint ?? "")
                .frame(width: DisplayPreferenceConstants.displayPickerWidth)
                .disabled(disabled)
                // 不要在 AppKit 仍聚焦时原地禁用弹出菜单，否则会触发 SwiftUI 布局循环。
                .id(disabled)
            }
            .settingsSearchTarget("screen")
            copyStatus(display.map { controller.copyStatus(for: $0) })
        }
        .padding(.vertical, SettingsWindowLayout.iconGap)
    }

    private func copyStatus(_ status: CopyStatus?) -> some View {
        let text = status?.text ?? (state: "不可用", hint: model.pickerStatus.detail)
        let editID = model.editID
        return HStack(spacing: SettingsWindowLayout.iconGap) {
            HStack(alignment: .firstTextBaseline, spacing: SettingsWindowLayout.labelGap) {
                Image(systemName: status == .shown ? "checkmark.circle.fill" : "info.circle")
                    .foregroundColor(.accentColor).accessibilityHidden(true)
                Text("\(CopyStatus.title)：\(text.state)").fontWeight(.medium).fixedSize()
                Text(text.hint).foregroundColor(contrast == .increased || controller.increaseContrast ? .primary : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, SettingsWindowLayout.labelGap)
            }
            .font(.callout)
            .accessibilityElement(children: .combine)
            if status == .retry, let display = model.selected {
                Spacer(minLength: 0)
                SettingsButton(title: CopyStatus.retryTitle) {
                    guard model.editID == editID, model.selected == display,
                          displays().filter({ $0.id == display.id }) == [display] else { return }
                    controller.retryCover(for: display)
                }
                .fixedSize()
            }
        }
        .background(SettingsSearchTarget(key: CopyStatus.searchKey).padding(-SettingsWindowLayout.labelGap))
    }

    @ViewBuilder
    private func displayRows(_ display: DisplayChoice) -> some View {
        let profile = model.edit(display)
        let editID = model.editID
        let overlap = profile.wrappedValue.hideOnOverlap
        let layout = model.selected.flatMap { controller.iconLayout(for: $0) }
        SettingsToggle("在此屏幕显示副本", detail: overlap
            ? "系统程序坞移到这里时，只显示系统程序坞。"
            : "系统程序坞所在的屏幕还需在“通用”中开启“\(GeneralPreference.includePrimaryScreen.title)”。", isOn: profile.isEnabled)
        DisplayPinSetPicker(store: controller.panels.pinSets, profile: profile)
        Divider()
        let hidesUnpinned = model.profile.runningItems == .hidden
        let runningDetail = hidesUnpinned && model.profile.recentApps == .system
            ? "固定图标保留运行标记。只看固定应用时，也请隐藏“最近应用”。"
            : "固定图标保留。其他应用可从菜单栏的“\(DisplayPreferenceConstants.runningMenuTitle)”打开。"
        SettingsRow("运行应用", detail: runningDetail) {
            Picker("运行应用", selection: profile.runningItems) {
                Text("镜像全部").tag(RunningItemMode.mirror)
                Text("本屏运行项").tag(RunningItemMode.local)
                Text(DisplayPreferenceConstants.hideUnpinnedTitle).tag(RunningItemMode.hidden)
            }
            .labelsHidden().pickerStyle(.segmented)
            .fixedSize()
            .accessibilityLabel("运行应用")
            .accessibilityHint(hidesUnpinned ? runningDetail : "本屏模式只显示在此屏幕有可见窗口的未固定应用。")
        }
        RunningExclusionSettings(profile: profile, issue: model.runningAppIssue) {
            guard model.editID == editID else { return }
            model.addRunningExclusion(for: display, using: chooseHiddenApp)
        }
        .defaultAppStorage(controller.defaults)
        .onDisappear { model.cancelRunningSelection() }
        Divider()
        recentAppsRow(profile.recentApps)
        Divider()
        notificationBadgeRow(profile.notificationBadge)
        if model.profile.notificationBadge == .dot {
            SettingsToggle(NotificationBadgeMode.systemDotTitle, detail: NotificationBadgeMode.systemDotDetail,
                           isOn: profile.includeSystemDots)
                .padding(.leading, SettingsWindowLayout.rowInset)
        }
        Divider()
        SettingsRow("位置") {
            Picker("位置", selection: profile.orientation) {
                Text("跟随系统").tag(DockOrientation?.none)
                Text("左侧").tag(DockOrientation?.some(.left))
                Text("底部").tag(DockOrientation?.some(.bottom))
                Text("右侧").tag(DockOrientation?.some(.right))
            }
            .labelsHidden().pickerStyle(.segmented)
            .frame(width: DisplayPreferenceConstants.controlWidth)
        }
        placementRows(profile, layout: layout)
        Divider()
        SettingsRow("自动隐藏", detail: overlap ? "关闭“窗口重叠时隐藏”后恢复。" : nil) {
            Picker("自动隐藏", selection: profile.autohide) {
                Text("跟随系统").tag(Bool?.none)
                Text("开启").tag(Bool?.some(true))
                Text("关闭").tag(Bool?.some(false))
            }
            .labelsHidden().pickerStyle(.segmented)
            .frame(width: DisplayPreferenceConstants.controlWidth)
            .disabled(overlap)
        }
        delayRows(profile)
        Divider()
        SettingsToggle("窗口重叠时隐藏", detail: """
            窗口挡住副本时收起，移开后恢复。指向屏幕边缘可临时唤出。
            本屏暂停“自动隐藏”和“为程序坞留出空间”。
            演示保护期间副本保持可见。“暂时隐藏所有副本”优先。
            """, isOn: profile.hideOnOverlap)
        Divider()
        let title = DisplayPreferenceConstants.fullScreenTitle
        let detail = model.canCustomize ? DisplayPreferenceConstants.fullScreenDetail
            : model.selectionHint ?? DisplayPreferenceConstants.fullScreenTemporary
        SettingsRow(title, detail: detail) {
            SettingsSwitch(title: title, detail: detail, isOn: profile.hideInFullScreen).fixedSize()
        }
        .disabled(!model.canCustomize)
        Divider()
        sizeRow("图标大小", value: profile.tileSize, range: DisplayPreferenceConstants.iconSizes,
                automatic: "跟随系统", fallback: controller.settings.tileSize, detail: iconSizeDetail(layout))
            .monospacedDigit()
        Divider()
        spacingRow(profile.iconSpacing, pageCount: layout?.pageCount)
        Divider()
        magnificationRows(profile, layout: layout)
        Divider()
        SettingsRow("重置本屏", detail: "重置这块屏幕的所有设置，包括保留的自定底板。") {
            let isDefault = profile.wrappedValue == DisplayPreferences()
            SettingsButton(title: "恢复此屏默认设置") {
                profile.wrappedValue = DisplayPreferences()
            }
            // 只改了间距也会启用重置；⌘F 跳到此按钮后，原地禁用聚焦按钮会触发布局循环。
            .fixedSize().disabled(isDefault).id(isDefault)
        }
    }

    @ViewBuilder
    private func delayRows(_ profile: Binding<DisplayPreferences>) -> some View {
        let prerequisite = model.delayPrerequisite(controller)
        let minimum = model.profile.protectSeams ? model.profile.seamDwell : nil
        let immediate = minimum == nil ? "触边后，下次检查时出现。" : "除接缝外，触边后下次检查时出现。"
        let reveal = prerequisite?.hint ?? (model.profile.revealDelay == .immediate
            ? immediate : "指针需在副本所在的屏边停留。")
        let retract = prerequisite == nil ? "移向预览时，多留一点时间。" : "本屏的选择已保留。"
        Divider()
        SettingsRow(DockRevealDelay.title, detail: reveal) {
            Picker(DockRevealDelay.title, selection: profile.revealDelay) {
                ForEach(DockRevealDelay.allCases, id: \.self) { Text($0.label) }
            }
            .labelsHidden().pickerStyle(.segmented)
            .frame(width: DisplayPreferenceConstants.controlWidth)
            .accessibilityHint(reveal)
        }
        .disabled(prerequisite != nil)
        Divider()
        seamRows(profile, prerequisite: prerequisite?.hint)
        Divider()
        SettingsRow(DockRetractDelay.title, detail: retract) {
            Picker(DockRetractDelay.title, selection: profile.retractDelay) {
                ForEach(DockRetractDelay.allCases, id: \.self) { Text($0.label) }
            }
            .labelsHidden().pickerStyle(.segmented)
            .frame(width: DisplayPreferenceConstants.controlWidth)
            .accessibilityHint(prerequisite?.hint ?? retract)
        }
        .disabled(prerequisite != nil)
        if prerequisite == nil {
            let base = model.profile.revealDelay.seconds(system: controller.settings.autohideDelay)
            let show = minimum?.effectiveDelay(base) ?? base
            let hide = model.profile.retractDelay.seconds
            SettingsRow("延迟示例", detail: minimum == nil ? "仅作示意，不唤出副本。" : "模拟接缝处的停留，不唤出副本。") {
                AutohideSample(reveal: show, retract: hide).id([show, hide])
            }
        }
    }

    @ViewBuilder
    private func seamRows(_ profile: Binding<DisplayPreferences>, prerequisite: String?) -> some View {
        let enabled = model.profile.protectSeams
        let detail = enabled ? "若“出现延迟”更长，以它为准。" : "开启“减少跨屏误触”后生效。"
        SettingsToggle(DockSeamDwell.protectionTitle,
                       detail: "快速穿过两屏接缝时不弹出副本。其他屏边不受影响。",
                       isOn: profile.protectSeams)
            .disabled(prerequisite != nil)
        Divider()
        SettingsRow(DockSeamDwell.title, detail: detail) {
            Picker(DockSeamDwell.title, selection: profile.seamDwell) {
                ForEach(DockSeamDwell.allCases, id: \.self) { Text($0.label) }
            }
            .labelsHidden().pickerStyle(.segmented)
            .frame(width: DisplayPreferenceConstants.controlWidth)
            .accessibilityHint(prerequisite ?? detail)
        }
        .disabled(prerequisite != nil || !enabled)
    }

    @ViewBuilder
    private func placementRows(_ profile: Binding<DisplayPreferences>, layout: DockWindow.IconLayout?) -> some View {
        let edge = model.profile.orientation ?? controller.settings.orientation
        let range = DockEdgeDistance.points
        let distance = Binding(get: { Double(profile.wrappedValue.edgeDistance) },
                               set: { profile.wrappedValue.edgeDistance = Int($0.rounded()) })
        let points = "\(model.profile.edgeDistance) 点"
        DockPlacementPreview(edge: edge, alignment: model.profile.alignment, distance: model.profile.edgeDistance,
                             layout: layout)
        Divider()
        SettingsRow(DockAlignment.title) {
            Picker("本屏副本对齐", selection: profile.alignment) {
                ForEach(DockAlignment.allCases, id: \.self) { Text($0.label(on: edge)) }
            }
            .labelsHidden().pickerStyle(.segmented)
            .frame(width: DisplayPreferenceConstants.controlWidth)
        }
        Divider()
        SettingsRow(DockEdgeDistance.title, detail: "\(range.lowerBound) 点贴边，最多 \(range.upperBound) 点。") {
            HStack {
                Slider(value: distance, in: Double(range.lowerBound)...Double(range.upperBound), step: 1) {
                    Text("本屏副本距屏边")
                }
                .labelsHidden()
                .accessibilityValue(points)
                Text(points).monospacedDigit()
                    .frame(width: DisplayPreferenceConstants.percentWidth, alignment: .trailing)
                    .accessibilityHidden(true)
            }
            .frame(width: DisplayPreferenceConstants.controlWidth)
        }
    }

    private func iconSizeDetail(_ layout: DockWindow.IconLayout?) -> String {
        let size = model.profile.tileSize
        let requested = (size ?? controller.settings.tileSize).formatted()
        let source = size == nil ? "跟随系统" : "设定"
        let actual = layout.map { "\n实际 \($0.size.formatted()) 点" } ?? ""
        return "\(source) \(requested) 点\(actual)"
    }

    private func spacingRow(_ spacing: Binding<DockIconSpacing>, pageCount: Int?) -> some View {
        let minimum = Int(DisplayPreferenceConstants.iconSizes.lowerBound)
        let detail: String
        switch pageCount {
        case 0: detail = "本屏空间有限，点“更多”选择项目。"
        case let count? where count > 1: detail = "本屏分为 \(count) 页，点箭头翻页。"
        default: detail = "自动缩小至 \(minimum) 点，仍放不下时分页。"
        }
        return SettingsRow(DockIconSpacing.title, detail: detail) {
            Picker(DockIconSpacing.title, selection: spacing) {
                ForEach(DockIconSpacing.allCases, id: \.self) { Text($0.label) }
            }
            .labelsHidden().pickerStyle(.segmented)
            .fixedSize()
            .accessibilityHint(detail)
        }
    }

    private var factorText: String {
        String(format: "%.2f×", model.profile.magnificationFactor)
    }

    private func magnificationDetail(_ layout: DockWindow.IconLayout?) -> String {
        let mode = model.profile.hoverMagnification
        if controller.reduceMotion, mode == .custom || (mode == .system && controller.settings.magnification) {
            return "“减少动态效果”已暂停放大，设置保留。"
        }
        switch mode {
        case .system:
            return controller.settings.magnification ? "系统程序坞已开启放大。" : "系统程序坞已关闭放大。"
        case .off:
            return "仍可显示名称和窗口预览。"
        case .custom:
            let cap = DisplayPreferenceConstants.iconSizes.upperBound
            guard let layout else { return "按实际图标大小放大，最高 \(Int(cap)) 点。" }
            let peak = layout.size * model.profile.magnificationFactor
            return peak > cap ? "上限 \(Int(cap)) 点，倍数已保留。" : "放大后最大 \(peak.formatted()) 点。"
        }
    }

    @ViewBuilder
    private func magnificationRows(_ profile: Binding<DisplayPreferences>, layout: DockWindow.IconLayout?) -> some View {
        let detail = magnificationDetail(layout)
        SettingsRow(DockMagnification.title, detail: detail) {
            Picker("本屏图标悬停放大", selection: profile.hoverMagnification) {
                ForEach(DockMagnification.allCases, id: \.self) { Text($0.label) }
            }
            .labelsHidden().pickerStyle(.segmented)
            .fixedSize()
            .accessibilityHint(detail)
        }
        Divider()
        let range = DockMagnification.percents
        let percent = Binding(get: { Double(profile.wrappedValue.magnificationPercent) }, set: { value in
            guard profile.wrappedValue.hoverMagnification == .custom else { return }
            profile.wrappedValue.magnificationPercent = Int(value.rounded())
        })
        let custom = model.profile.hoverMagnification == .custom
        SettingsRow(DockMagnification.factorTitle) {
            HStack {
                Slider(value: percent, in: Double(range.lowerBound)...Double(range.upperBound),
                       step: Double(DockMagnification.step)) { Text("本屏图标放大倍数") }
                    .labelsHidden()
                    .accessibilityValue(factorText)
                Text(factorText).monospacedDigit().fixedSize()
                    .accessibilityHidden(true)
            }
            .frame(width: DisplayPreferenceConstants.controlWidth)
        }
        .foregroundColor(custom ? .primary : .secondary)
        .disabled(!custom)
    }

    private func recentAppsRow(_ selection: Binding<RecentAppMode>) -> some View {
        let follows = selection.wrappedValue == .system
        let available = controller.settings.includesRecentApps
        let detail = follows && !available ? "系统未显示最近应用，本屏也不显示。"
            : "只隐藏本屏的最近应用区，固定和运行应用仍按原设置显示。"
        return SettingsRow(RecentAppMode.title, detail: detail) {
            VStack(alignment: .trailing, spacing: SettingsWindowLayout.iconGap) {
                Picker(RecentAppMode.title, selection: selection) {
                    Text("跟随系统").tag(RecentAppMode.system)
                    Text("隐藏").tag(RecentAppMode.hidden)
                }
                .labelsHidden().pickerStyle(.segmented)
                .accessibilityHint(detail)
                recentAppsSample(shown: follows && available)
            }
            .frame(width: DisplayPreferenceConstants.controlWidth, alignment: .trailing)
        }
    }

    private func recentAppsSample(shown: Bool) -> some View {
        let size = SettingsWindowLayout.iconSize
        let apps = model.profile.runningItems == .hidden ? "固定应用" : "固定和运行应用"
        func icon(_ item: DockItem) -> some View {
            Image(nsImage: IconCache.image(for: item)).resizable().frame(width: size, height: size)
        }
        return HStack(spacing: SettingsWindowLayout.labelGap) {
            Text("示例").padding(.trailing, SettingsWindowLayout.labelGap)
            icon(DockPreviewSample.front)
            icon(DockPreviewSample.messages)
            if shown {
                Divider()
                icon(DockPreviewSample.photos)
                Text("最近")
            }
            Divider()
            Image(systemName: "folder.fill").foregroundColor(.accentColor)
        }
        .frame(height: size)
        .font(.callout).foregroundStyle(.secondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(shown ? "示例：\(apps)、最近应用、文件" : "示例：\(apps)、文件")
    }

    private func notificationBadgeRow(_ selection: Binding<NotificationBadgeMode>) -> some View {
        SettingsRow(NotificationBadgeMode.title, detail: NotificationBadgeMode.detail) {
            Picker(NotificationBadgeMode.title, selection: selection) {
                ForEach(NotificationBadgeMode.allCases, id: \.self) { Text($0.label) }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .frame(width: DisplayPreferenceConstants.displayPickerWidth)
            .accessibilityHint("仅圆点默认只提示非零数字。不改变系统通知设置。")
        }
        .environment(\.settingsSearchPage, nil)
        .settingsSearchTarget(NotificationBadgeMode.searchKey)
    }

    private var scopeRow: some View {
        let detail = model.editsDisplayShelf ? nil : "只影响跟随全局的副本。"
        return SettingsRow(ShelfEditor.scope, detail: detail) {
            Picker(ShelfEditor.scope, selection: $model.editsDisplayShelf) {
                Text(ShelfEditor.global).tag(false)
                Text(ShelfEditor.display).tag(true)
            }
            .labelsHidden().pickerStyle(.segmented)
            .fixedSize()
            .accessibilityHint(detail ?? "在上方选择要编辑的显示器。")
        }
    }

    private var modeRow: some View {
        let detail = model.selectionHint ?? (!model.canCustomize ? ShelfEditor.temporary
            : model.profile.shelf == nil ? "首次自定从当前全局样式开始。" : "切回跟随会保留本屏的自定值。")
        return SettingsRow(ShelfEditor.mode, detail: detail) {
            Picker(ShelfEditor.mode, selection: model.customShelf) {
                Text(ShelfEditor.follow).tag(false)
                Text(ShelfEditor.custom).tag(true)
            }
            .labelsHidden().pickerStyle(.segmented)
            .fixedSize()
            .accessibilityHint(detail)
            .disabled(!model.canCustomize)
            .id(model.editID)
        }
    }

    private var presetRow: some View {
        let id = model.shelfEditID
        let choice = model.presetChoice
        let applied = model.appliedPreset?.rawValue ?? "自定"
        let status = model.candidate.map { "正在预览：\($0.rawValue)" } ?? "已应用：\(applied)"
        let prerequisite = model.canCustomize ? "请先选择“本屏自定”。" : "请选择可自定的屏幕。"
        let hint = model.canUsePresets ? status : prerequisite
        let help = model.canUsePresets ? "选择后仅预览。⌘回车应用，Esc 取消，⌘Z 撤销。" : prerequisite
        // 把状态放在标题旁，最小窗口打开时也要看得见完整的预览底板。
        return HStack(spacing: SettingsWindowLayout.iconGap) {
            Text(ShelfPreset.title).fixedSize()
            Text(hint).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: SettingsWindowLayout.iconGap)
            HStack(spacing: SettingsWindowLayout.iconGap) {
                if let candidate = model.candidate {
                    SettingsButton(title: "取消", label: "取消预览", isCancel: presetFocused) {
                        choice.wrappedValue = nil
                    }
                    SettingsButton(title: "应用", label: model.editsDisplayShelf ? "应用到本屏" : "应用到全局",
                                   prominent: true, commandKey: presetFocused ? "\r" : nil) {
                        model.applyPreset(candidate, for: id, online: displays())
                    }
                } else if model.undoShelf != nil {
                    SettingsButton(title: "撤销", label: "撤销上次应用的预设", commandKey: presetFocused ? "z" : nil) {
                        model.undoPreset(for: id, online: displays())
                    }
                }
                Picker(ShelfPreset.title, selection: choice) {
                    if model.appliedPreset == nil { Text("自定").tag(ShelfPreset?.none).disabled(true) }
                    ForEach(ShelfPreset.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
                }
                .labelsHidden().pickerStyle(.menu)
                .focused($presetFocused)
                .accessibilityHint(model.canUsePresets ? status + "。" + help : help)
                .help(help)
                .background(SettingsSearchTarget(key: ShelfPreset.searchKey).padding(-SettingsWindowLayout.iconGap))
            }
            .fixedSize()
        }
        .padding(.vertical, SettingsWindowLayout.iconGap)
        .environment(\.settingsSearchPage, nil)
        .disabled(!model.canUsePresets)
        .id(id)
    }

    private func shelfStyle(_ editor: Binding<DockStyle>) -> DockStyle {
        var style = editor.wrappedValue
        style.reduceTransparency = reduceTransparency
        style.increaseContrast = controller.increaseContrast
        return style
    }

    private func previewStyle(_ style: DockStyle) -> DockStyle {
        model.candidate?.shelf.applying(to: style) ?? style
    }

    private func shelfGroup(_ editor: Binding<DockStyle>) -> some View {
        let local = model.editsDisplayShelf
        let custom = model.customShelf.wrappedValue
        let mode = model.profile.hoverMagnification
        let magnification = mode == .custom ? mode.label + " " + factorText : mode.label
        let style = shelfStyle(editor)
        return SettingsGroup {
            displayPicker
            Divider()
            scopeRow
            if local {
                Divider()
                modeRow
            }
            Divider()
            VStack(spacing: 0) {
                presetRow
                Divider()
                DockAppearancePreview(style: previewStyle(style), showIndicators: controller.settings.showIndicators,
                                      activeMark: model.activeAppMark, badge: model.profile.notificationBadge,
                                      runningMark: model.runningAppMark,
                                      iconSpacing: local ? model.profile.iconSpacing : .standard,
                                      magnification: local ? magnification : nil,
                                      scope: local ? (custom ? ShelfEditor.custom : ShelfEditor.follow) : ShelfEditor.global)
                shelfRows(editor, style: style)
                    .disabled(local && (!model.canCustomize || !custom))
                    .id(model.shelfEditID)
            }
            .environment(\.settingsSearchPrefix, local ? ShelfEditor.displayPrefix : "")
        }
    }

    private func shelfRows(_ editor: Binding<DockStyle>, style: DockStyle) -> some View {
        let preferences = editor.appearance
        return VStack(spacing: 0) {
            SettingsRow("主题") {
                Picker("主题", selection: preferences.theme) {
                    Text("跟随系统").tag(DockAppearance.Theme.system)
                    Text("浅色").tag(DockAppearance.Theme.light)
                    Text("深色").tag(DockAppearance.Theme.dark)
                }
                .labelsHidden().pickerStyle(.segmented)
                .frame(width: DisplayPreferenceConstants.controlWidth)
            }
            Divider()
            shelfMaterialRow(editor.shelfMaterial)
            Divider()
            shelfBorderRow(editor.shelfBorder, style: style)
            Divider()
            shelfTintRows(editor.shelfTint)
            Divider()
            SettingsRow("背景不透明度", detail: style.usesSolidShelf ? DockShelfMaterial.opacityHint : "0% 只隐藏底板。") {
                HStack {
                    Slider(value: preferences.opacity, in: DisplayPreferenceConstants.opacity) {
                        Text("背景不透明度")
                    }
                    .labelsHidden()
                    Text(style.appearance.opacity, format: .percent.precision(.fractionLength(0)))
                        .monospacedDigit()
                        .frame(width: DisplayPreferenceConstants.percentWidth, alignment: .trailing)
                }
                .frame(width: DisplayPreferenceConstants.controlWidth)
                .disabled(style.usesSolidShelf)
            }
            Divider()
            sizeRow("圆角", value: preferences.cornerRadius, range: DisplayPreferenceConstants.cornerRadii,
                    automatic: "自动", fallback: DockMetrics(settings: model.profile.applying(to: controller.settings)).cornerRadius)
        }
    }

    private var globalGroup: some View {
        SettingsGroup("所有副本的外观") {
            SettingsToggle("暂时隐藏所有副本", detail: "关闭此项或重启 DockEcho 即可恢复。", isOn: $controller.copiesHidden)
            Divider()
            shelfShadowRow
            Divider()
            activeAppRow
            Divider()
            runningMarkRow
            Divider()
            hoverNameRow
            Divider()
            SettingsToggle("显示窗口数量", detail: "左下角显示可见窗口数，不含最小化窗口。本屏模式只统计本屏，与通知角标无关。",
                           isOn: model.editAppearance.showsWindowCounts)
            Divider()
            SettingsRow("重置全局外观", detail: "重置全局底板、投影、前台和运行标记、悬停名称及窗口数量。保留各屏自定值。") {
                // 搜索聚焦后按空格重置时，不在原焦点按钮上同步禁用它，以免焦点回写触发布局循环。
                SettingsButton(title: "恢复默认外观", action: model.resetAppearance)
                    .fixedSize().disabled(model.usesDefaultAppearance)
                    .id(model.usesDefaultAppearance)
            }
        }
    }

    private var shelfShadowRow: some View {
        let style = previewStyle(shelfStyle(model.editShelf))
        let detail: String
        if model.shelfShadow == .soft && style.increaseContrast {
            detail = "“提高对比度”已暂停投影，关闭后恢复。"
        } else if model.shelfShadow == .soft && style.shelfOpacity == 0 {
            detail = "预览底板为 0%，不显示投影。"
        } else {
            detail = "沿底板外缘投影，不影响图标。"
        }
        return SettingsRow(DockShelfShadow.title, detail: detail) {
            Picker(DockShelfShadow.title, selection: $model.shelfShadow) {
                ForEach(DockShelfShadow.allCases, id: \.self) { Text($0.label) }
            }
            .labelsHidden().pickerStyle(.segmented)
            .frame(width: DisplayPreferenceConstants.displayPickerWidth)
            .accessibilityHint(detail)
        }
    }

    private var runningMarkRow: some View {
        let detail = controller.settings.showIndicators
            ? "只区分已隐藏的应用。最小化窗口不算隐藏。"
            : "系统已关闭运行指示。重新开启后才会显示标记。"
        return SettingsRow(RunningAppMark.title, detail: detail) {
            VStack(spacing: SettingsWindowLayout.iconGap) {
                Picker(RunningAppMark.title, selection: $model.runningAppMark) {
                    ForEach(RunningAppMark.allCases, id: \.self) { Text($0.label) }
                }
                .labelsHidden().pickerStyle(.segmented)
                .accessibilityHint(detail)
                RunningMarkSample(showIndicators: controller.settings.showIndicators,
                                  runningMark: model.runningAppMark, activeMark: model.activeAppMark)
            }
            .frame(width: DisplayPreferenceConstants.controlWidth)
        }
    }

    private var hoverNameRow: some View {
        SettingsRow(HoverNameMode.title, detail: model.hoverName.detail) {
            VStack(alignment: .trailing, spacing: SettingsWindowLayout.iconGap) {
                Picker(HoverNameMode.title, selection: $model.hoverName) {
                    ForEach(HoverNameMode.allCases, id: \.self) { Text($0.label) }
                }
                .labelsHidden().pickerStyle(.segmented)
                .accessibilityHint(model.hoverName.detail)
                HoverNameSample(mode: model.hoverName)
            }
            .frame(width: DisplayPreferenceConstants.controlWidth)
        }
    }

    private func shelfMaterialRow(_ material: Binding<DockShelfMaterial>) -> some View {
        let detail = reduceTransparency ? DockShelfMaterial.reducedHint : "实色会遮住底板下的背景。"
        return SettingsRow(DockShelfMaterial.title, detail: detail) {
            Picker(DockShelfMaterial.title, selection: material) {
                Text("半透明").tag(DockShelfMaterial.translucent)
                Text("实色").tag(DockShelfMaterial.solid)
            }
            .labelsHidden().pickerStyle(.segmented)
            .frame(width: DisplayPreferenceConstants.controlWidth, alignment: .trailing)
            .accessibilityHint(detail)
            .disabled(reduceTransparency)
        }
    }

    private func shelfBorderRow(_ border: Binding<DockShelfBorder>, style: DockStyle) -> some View {
        let detail: String
        if style.shelfOpacity == 0 {
            detail = "不透明度为 0%，边线随底板隐藏。"
        } else if style.increaseContrast {
            detail = "已开启“提高对比度”，暂用清晰边线。关闭后恢复所选边线。"
        } else {
            detail = "细边线 1 像素，清晰边线 1 点。"
        }
        return SettingsRow(DockShelfBorder.title, detail: detail) {
            Picker(DockShelfBorder.title, selection: border) {
                ForEach(DockShelfBorder.allCases, id: \.self) { Text($0.label) }
            }
            .labelsHidden().pickerStyle(.segmented)
            .frame(width: DisplayPreferenceConstants.controlWidth, alignment: .trailing)
            .accessibilityHint(detail)
        }
    }

    @ViewBuilder
    private func shelfTintRows(_ tint: Binding<DockShelfTint>) -> some View {
        SettingsRow(ShelfTintDefaults.title) {
            if tint.wrappedValue.mode == .custom {
                ShelfColorWell(selection: tint.custom)
                    .fixedSize()
                    .settingsSearchTarget(ShelfTintDefaults.colorKey)
            }
            Picker(ShelfTintDefaults.title, selection: tint.mode) {
                Text("无").tag(DockShelfTint.Mode.none)
                Text("系统强调色").tag(DockShelfTint.Mode.accent)
                Text(ShelfTintDefaults.colorTitle).tag(DockShelfTint.Mode.custom)
            }
            .labelsHidden().pickerStyle(.segmented)
            .frame(width: DisplayPreferenceConstants.controlWidth)
            .settingsSearchTarget(ShelfTintDefaults.searchKey)
        }
        .environment(\.settingsSearchPage, nil)
        Divider()
        let strength = Binding(get: { Double(tint.wrappedValue.strength) },
                               set: { tint.wrappedValue.strength = Int($0.rounded()) })
        let percent = "\(tint.wrappedValue.strength)%"
        SettingsRow(ShelfTintDefaults.strengthTitle) {
            HStack {
                Slider(value: strength, in: 0...Double(ShelfTintDefaults.strengths.upperBound), step: 1) {
                    Text(ShelfTintDefaults.strengthTitle)
                }
                .labelsHidden()
                .accessibilityValue(percent)
                Text(percent).monospacedDigit()
                    .frame(width: DisplayPreferenceConstants.percentWidth, alignment: .trailing)
                    .accessibilityHidden(true)
            }
            .frame(width: DisplayPreferenceConstants.controlWidth)
        }
        .foregroundColor(tint.wrappedValue.mode == .none ? .secondary : .primary)
        .disabled(tint.wrappedValue.mode == .none)
    }

    private var activeAppRow: some View {
        let detail = controller.settings.showIndicators
            ? "短线标出接收键盘输入的应用，不表示窗口在本屏。"
            : "系统已关闭运行指示。重新开启后才会显示标记。"
        return SettingsRow(ActiveAppMark.title, detail: detail) {
            Picker(ActiveAppMark.title, selection: $model.activeAppMark) {
                ForEach(ActiveAppMark.allCases, id: \.self) { Text($0.label) }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .frame(width: DisplayPreferenceConstants.displayPickerWidth)
            .accessibilityHint(detail)
        }
    }

    private func sizeRow(_ title: String, value: Binding<CGFloat?>, range: ClosedRange<CGFloat>,
                         automatic: String, fallback: CGFloat, detail: String? = nil) -> some View {
        let follows = Binding(get: { value.wrappedValue == nil },
                              set: { value.wrappedValue = $0 ? nil : fallback.rounded() })
        let points = Binding(get: { value.wrappedValue ?? fallback }, set: { value.wrappedValue = $0.rounded() })
        return SettingsRow(title, detail: detail ?? value.wrappedValue.map { "\(Int($0)) 点" }) {
            HStack {
                Slider(value: points, in: range) { Text(title) }
                    .labelsHidden()
                    .disabled(follows.wrappedValue)
                Toggle(automatic, isOn: follows)
                    .toggleStyle(.checkbox)
                    .accessibilityLabel("\(title) \(automatic)")
                    .fixedSize()
            }
            .frame(width: DisplayPreferenceConstants.controlWidth)
        }
    }
}
