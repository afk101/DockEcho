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
    @Published private(set) var displays: [DisplayChoice] = []
    @Published private(set) var selected: DisplayChoice?
    @Published private(set) var profile = DisplayPreferences()
    @Published private(set) var runningAppIssue: String?
    private var pendingRunningApp: PresentationRequest?
    @Published private(set) var appearance: DockAppearance
    @Published var shelfMaterial: DockShelfMaterial {
        didSet {
            if shelfMaterial != oldValue { shelfMaterial.save(defaults: defaults) }
        }
    }
    @Published var shelfTint: DockShelfTint {
        didSet {
            if shelfTint != oldValue { shelfTint.save(defaults: defaults) }
        }
    }
    @Published var shelfBorder: DockShelfBorder {
        didSet {
            if shelfBorder != oldValue { shelfBorder.save(defaults: defaults) }
        }
    }
    @Published var activeAppMark: ActiveAppMark {
        didSet {
            if activeAppMark != oldValue { activeAppMark.save(defaults: defaults) }
        }
    }

    init(defaults: UserDefaults, displays: [DisplayChoice], target: Target? = nil) {
        self.defaults = defaults
        self.target = target
        appearance = DockAppearance.load(defaults: defaults)
        shelfMaterial = DockShelfMaterial.load(defaults: defaults)
        shelfTint = DockShelfTint.load(defaults: defaults)
        shelfBorder = DockShelfBorder.load(defaults: defaults)
        activeAppMark = ActiveAppMark.load(defaults: defaults)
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
        profile = target.map { DisplayPreferences.load(for: $0.display.id, defaults: defaults) } ?? DisplayPreferences()
    }

    func endEditing() {
        // 断开又重连时 UUID 相同，但之前生成的绑定和应用选择请求已经失效。
        editID = UUID()
        cancelRunningSelection()
    }

    func edit(_ display: DisplayChoice) -> Binding<DisplayPreferences> {
        Binding(get: { self.profile }, set: { [editID] value in
            // A control from a detached display must never write into the newly selected screen.
            guard self.editID == editID, self.selected?.id == display.id,
                  !self.defaults.presentationProtected, value != self.profile else { return }
            self.cancelRunningSelection()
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

    var editAppearance: Binding<DockAppearance> {
        Binding(get: { self.appearance }, set: { value in
            guard value != self.appearance else { return }
            self.appearance = value
            value.save(defaults: self.defaults)
        })
    }

    var usesDefaultAppearance: Bool {
        appearance == DockAppearance() && shelfMaterial == .translucent && shelfTint == DockShelfTint()
            && shelfBorder == .original && activeAppMark == .dot
    }

    func resetAppearance() {
        shelfMaterial = .translucent
        shelfTint = DockShelfTint()
        shelfBorder = .original
        activeAppMark = .dot
        editAppearance.wrappedValue = DockAppearance()
    }
}

/// The settings host provides the title, margins and vertical scroll view.
@MainActor
struct DisplaySettingsPage: View {
    @ObservedObject private var controller: DockController
    @StateObject private var model: DisplaySettingsModel
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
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
            SettingsGroup {
                SettingsToggle("暂时隐藏所有副本", detail: "关闭此项或重启 DockEcho 即可恢复。", isOn: $controller.copiesHidden)
                Divider()
                displayPicker
            }
            appearanceGroup(model.editAppearance)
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
        return SettingsRow(status.title, detail: status.detail) {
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
        .environment(\.settingsSearchPage, nil)
        .settingsSearchTarget("screen")
    }

    @ViewBuilder
    private func displayRows(_ display: DisplayChoice) -> some View {
        let profile = model.edit(display)
        let editID = model.editID
        let overlap = profile.wrappedValue.hideOnOverlap
        SettingsToggle("在此屏幕显示副本", detail: overlap
            ? "系统程序坞移到这里时，只显示系统程序坞。"
            : "系统程序坞所在的屏幕还需在“通用”中开启“\(GeneralPreference.includePrimaryScreen.title)”。", isOn: profile.isEnabled)
        DisplayPinSetPicker(store: controller.panels.pinSets, profile: profile)
        Divider()
        SettingsRow("运行应用", detail: "固定图标保留。其他应用可从菜单栏的“\(DisplayPreferenceConstants.runningMenuTitle)”打开。") {
            Picker("运行应用", selection: profile.runningItems) {
                Text("镜像全部").tag(RunningItemMode.mirror)
                Text("本屏运行项").tag(RunningItemMode.local)
            }
            .labelsHidden().pickerStyle(.segmented)
            .frame(width: DisplayPreferenceConstants.controlWidth, alignment: .trailing)
            .accessibilityHint("本屏模式只显示在此屏幕有可见窗口的未固定应用。")
        }
        RunningExclusionSettings(profile: profile, issue: model.runningAppIssue) {
            guard model.editID == editID else { return }
            model.addRunningExclusion(for: display, using: chooseHiddenApp)
        }
        .defaultAppStorage(controller.defaults)
        .onDisappear { model.cancelRunningSelection() }
        Divider()
        notificationBadgeRow(profile.notificationBadge)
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
        Divider()
        SettingsRow("自动隐藏", detail: overlap ? "关闭下方选项后恢复。" : nil) {
            Picker("自动隐藏", selection: profile.autohide) {
                Text("跟随系统").tag(Bool?.none)
                Text("开启").tag(Bool?.some(true))
                Text("关闭").tag(Bool?.some(false))
            }
            .labelsHidden().pickerStyle(.segmented)
            .frame(width: DisplayPreferenceConstants.controlWidth)
            .disabled(overlap)
        }
        Divider()
        SettingsToggle("窗口重叠时隐藏", detail: """
            窗口挡住副本时收起，移开后恢复。指向屏幕边缘可临时唤出。
            本屏暂停“自动隐藏”和“为程序坞留出空间”。
            演示保护期间副本保持可见。“暂时隐藏所有副本”优先。
            """, isOn: profile.hideOnOverlap)
        Divider()
        sizeRow("图标大小", value: profile.tileSize, range: DisplayPreferenceConstants.iconSizes,
                automatic: "跟随系统", fallback: controller.settings.tileSize)
        Divider()
        resetButton("恢复此屏默认设置", disabled: profile.wrappedValue == DisplayPreferences()) {
            profile.wrappedValue = DisplayPreferences()
        }
    }

    private func notificationBadgeRow(_ selection: Binding<NotificationBadgeMode>) -> some View {
        SettingsRow(NotificationBadgeMode.title, detail: NotificationBadgeMode.detail) {
            Picker(NotificationBadgeMode.title, selection: selection) {
                ForEach(NotificationBadgeMode.allCases, id: \.self) { Text($0.label) }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .frame(width: DisplayPreferenceConstants.displayPickerWidth)
            .accessibilityHint("系统程序坞有非零数字时才显示圆点。不改变系统通知设置。")
        }
        .environment(\.settingsSearchPage, nil)
        .settingsSearchTarget(NotificationBadgeMode.searchKey)
    }

    private func appearanceGroup(_ preferences: Binding<DockAppearance>) -> some View {
        let style = DockStyle(appearance: model.appearance, shelfMaterial: model.shelfMaterial, shelfTint: model.shelfTint,
                              shelfBorder: model.shelfBorder, reduceTransparency: reduceTransparency,
                              increaseContrast: controller.increaseContrast)
        return SettingsGroup("所有副本的外观") {
            DockAppearancePreview(style: style, showIndicators: controller.settings.showIndicators,
                                  activeMark: model.activeAppMark, badge: model.profile.notificationBadge)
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
            shelfMaterialRow
            Divider()
            shelfBorderRow(style)
            Divider()
            shelfTintRows
            Divider()
            SettingsRow("背景不透明度", detail: style.usesSolidShelf ? DockShelfMaterial.opacityHint : "0% 只隐藏底板。") {
                HStack {
                    Slider(value: preferences.opacity, in: DisplayPreferenceConstants.opacity) {
                        Text("背景不透明度")
                    }
                    .labelsHidden()
                    Text(model.appearance.opacity, format: .percent.precision(.fractionLength(0)))
                        .monospacedDigit()
                        .frame(width: DisplayPreferenceConstants.percentWidth, alignment: .trailing)
                }
                .frame(width: DisplayPreferenceConstants.controlWidth)
                .disabled(style.usesSolidShelf)
            }
            Divider()
            sizeRow("圆角", value: preferences.cornerRadius, range: DisplayPreferenceConstants.cornerRadii,
                    automatic: "自动", fallback: DockMetrics(settings: model.profile.applying(to: controller.settings)).cornerRadius)
            Divider()
            activeAppRow
            Divider()
            SettingsToggle("显示窗口数量", detail: "左下角显示可见窗口数，不含最小化窗口。本屏模式只统计本屏，与通知角标无关。",
                           isOn: preferences.showsWindowCounts)
            Divider()
            resetButton("恢复默认外观", disabled: model.usesDefaultAppearance, action: model.resetAppearance)
        }
    }

    private var shelfMaterialRow: some View {
        let detail = reduceTransparency ? DockShelfMaterial.reducedHint : "实色会遮住底板下的背景。"
        return SettingsRow(DockShelfMaterial.title, detail: detail) {
            Picker(DockShelfMaterial.title, selection: $model.shelfMaterial) {
                Text("半透明").tag(DockShelfMaterial.translucent)
                Text("实色").tag(DockShelfMaterial.solid)
            }
            .labelsHidden().pickerStyle(.segmented)
            .frame(width: DisplayPreferenceConstants.controlWidth, alignment: .trailing)
            .accessibilityHint(detail)
            .disabled(reduceTransparency)
        }
    }

    private func shelfBorderRow(_ style: DockStyle) -> some View {
        let detail: String
        if style.shelfOpacity == 0 {
            detail = "不透明度为 0%，边线随底板隐藏。"
        } else if style.increaseContrast {
            detail = "已开启“提高对比度”，暂用清晰边线。关闭后恢复所选边线。"
        } else {
            detail = "细边线 1 像素，清晰边线 1 点。"
        }
        return SettingsRow(DockShelfBorder.title, detail: detail) {
            Picker(DockShelfBorder.title, selection: $model.shelfBorder) {
                ForEach(DockShelfBorder.allCases, id: \.self) { Text($0.label) }
            }
            .labelsHidden().pickerStyle(.segmented)
            .frame(width: DisplayPreferenceConstants.controlWidth, alignment: .trailing)
            .accessibilityHint(detail)
        }
    }

    @ViewBuilder
    private var shelfTintRows: some View {
        SettingsRow(ShelfTintDefaults.title) {
            if model.shelfTint.mode == .custom {
                ShelfColorWell(selection: $model.shelfTint.custom)
                    .fixedSize()
                    .settingsSearchTarget(ShelfTintDefaults.colorKey)
            }
            Picker(ShelfTintDefaults.title, selection: $model.shelfTint.mode) {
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
        let strength = Binding(get: { Double(model.shelfTint.strength) },
                               set: { model.shelfTint.strength = Int($0.rounded()) })
        let percent = "\(model.shelfTint.strength)%"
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
        .foregroundColor(model.shelfTint.mode == .none ? .secondary : .primary)
        .disabled(model.shelfTint.mode == .none)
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
                         automatic: String, fallback: CGFloat) -> some View {
        let follows = Binding(get: { value.wrappedValue == nil },
                              set: { value.wrappedValue = $0 ? nil : fallback.rounded() })
        let points = Binding(get: { value.wrappedValue ?? fallback }, set: { value.wrappedValue = $0.rounded() })
        return SettingsRow(title, detail: value.wrappedValue.map { "\(Int($0)) 点" }) {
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

    private func resetButton(_ title: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        HStack {
            Spacer()
            SettingsButton(title: title, action: action).fixedSize().disabled(disabled)
        }
        .padding(.vertical, SettingsWindowLayout.rowSpacing)
    }
}
