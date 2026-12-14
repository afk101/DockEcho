import SwiftUI

@MainActor
struct GeneralSettingsPage: View {
    let settings: DockEchoSettings
    @AppStorage(MoveUndoDefaults.enabled) private var undoEnabled = MoveUndoDefaults.enabledByDefault
    @AppStorage(MoveUndoDefaults.duration) private var undoSeconds = MoveUndoDefaults.defaultSeconds

    @AppStorage(OffscreenDefaults.enabled) private var recoveryEnabled = OffscreenDefaults.enabledByDefault
    @AppStorage(OffscreenDefaults.keepSize) private var keepSize = OffscreenDefaults.keepSizeByDefault

    var body: some View {
        VStack(spacing: SettingsWindowLayout.sectionGap) {
            SettingsGroup(SettingsWindowText.displaysGroup) {
                PreferenceToggle(.includePrimaryScreen) { settings.controller.includePrimaryScreen = $0 }
                Divider()
                PreferenceToggle(.openOnClickedDisplay, apply: settings.setMoveEnabled)
                Divider()
                PreferenceToggle(.keepWindowsClearOfDock)
                Divider()
                FitExceptionSettings(defaults: settings.controller.defaults, privacy: settings.privacy)
            }
            SettingsGroup(SettingsWindowText.windowsGroup) {
                PreferenceToggle(.showWindowPreviews) { settings.previews.enabled = $0 }
            }
            SettingsGroup("跨屏移动") {
                SettingsToggle("允许撤销跨屏移动", detail: "DockEcho 移动窗口后，可从提示或菜单栏撤销最近一次移动。",
                               isOn: $undoEnabled)
                Divider()
                SettingsRow("撤销时限") {
                    Picker("撤销时限", selection: Binding(get: { MoveUndoDefaults.validated(undoSeconds) },
                                                         set: { undoSeconds = $0 })) {
                        ForEach(MoveUndoDefaults.seconds, id: \.self) { seconds in
                            Text("\(seconds) 秒").tag(seconds)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .disabled(!undoEnabled)
                }
            }
            SettingsGroup("屏外窗口") {
                SettingsToggle("启用找回屏外窗口", detail: "从菜单栏选择一扇完全在屏外的窗口，移到指针所在屏幕。需要辅助功能权限，遵守预览隐私设置。",
                               isOn: $recoveryEnabled)
                Divider()
                SettingsToggle("只找回能保留原大小的窗口", detail: "默认保留大小，放不下时才尝试缩小。开启后跳过需要缩小的窗口。",
                               isOn: $keepSize)
                    .disabled(!recoveryEnabled)
            }
            PermissionStatusGroup(status: settings.permissions)
        }
    }
}

private struct PreferenceToggle: View {
    let preference: GeneralPreference
    @AppStorage private var isOn: Bool

    // Reuse the menu's setters for live changes, without running side effects merely on appearance.
    let apply: ((Bool) -> Void)?

    init(_ preference: GeneralPreference, apply: ((Bool) -> Void)? = nil) {
        self.apply = apply
        self.preference = preference
        _isOn = AppStorage(wrappedValue: preference.defaultValue, preference.key)
    }

    var body: some View {
        SettingsToggle(preference.title, detail: preference.detail, isOn: Binding(get: { isOn }, set: apply ?? { isOn = $0 }))
    }
}

/// Keep the list collapsed when General is rebuilt after presentation protection.
struct FitExceptionSettings: View {
    let defaults: UserDefaults
    @ObservedObject var privacy: PreviewPrivacy
    let chooseApp: () -> URL?
    let appName: (String) -> String?

    @AppStorage(GeneralPreference.keepWindowsClearOfDock.key)
    private var enabled = GeneralPreference.keepWindowsClearOfDock.defaultValue
    @State private var exceptions: FitExceptions?
    @State private var expanded = false
    @State private var feedback: String?
    @State private var pending: PresentationRequest?

    init(defaults: UserDefaults, privacy: PreviewPrivacy, chooseApp: @escaping () -> URL? = PreviewAppPicker.choose,
         appName: @escaping (String) -> String? = PreviewAppPicker.name) {
        self.defaults = defaults
        self.privacy = privacy
        self.chooseApp = chooseApp
        self.appName = appName
        _exceptions = State(initialValue: defaults.presentationProtected ? nil : FitExceptions(defaults))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if privacy.presentationProtected {
                SettingsRow("例外应用", detail: "演示保护已开启，名单已隐藏。") { EmptyView() }
            } else if let exceptions {
                controls(exceptions).disabled(!enabled)
                if enabled && expanded { rows(exceptions).environment(\.settingsSearchPage, nil) }
            } else {
                SettingsRow("例外应用", detail: "无法读取名单，已暂停自动留边。原名单未更改。") { EmptyView() }
            }
        }
        .onReceive(privacy.presentationChanged) { protected in
            close()
            exceptions = protected ? nil : FitExceptions(defaults)
        }
        .onChange(of: enabled) { _ in close() }
        .onDisappear(perform: close)
    }

    private func controls(_ list: FitExceptions) -> some View {
        let detail = enabled ? "所选应用的贴边窗口不会自动缩小。" : "自动留边已关闭，原名单已保留。"
        return SettingsRow("例外应用", detail: feedback ?? detail) {
            if enabled && !list.bundleIDs.isEmpty {
                SettingsButton(title: expanded ? "收起" : "查看 \(list.bundleIDs.count) 项") {
                    feedback = nil
                    expanded.toggle()
                }.fixedSize()
            }
            SettingsButton(title: "添加应用…", label: "添加留边例外应用") { add(to: list) }.fixedSize()
        }
    }

    private func rows(_ list: FitExceptions) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(list.bundleIDs, id: \.self) { id in
                let name = appName(id)
                let label = name.map { "\($0)，\(id)" } ?? id
                Divider()
                SettingsRow(name ?? id, detail: name == nil ? nil : id) {
                    SettingsButton(title: "移除", label: "从留边例外中移除 \(label)") {
                        save(id, excluded: false, in: list)
                    }.fixedSize()
                }
            }
        }
    }

    private func close() {
        pending = nil
        feedback = nil
        expanded = false
    }

    private func add(to list: FitExceptions) {
        let request = privacy.presentationRequest()
        guard request.isCurrent, pending == nil,
              GeneralPreference.keepWindowsClearOfDock.value(in: defaults) else { return }
        pending = request
        defer { pending = nil }
        feedback = nil
        guard let url = chooseApp(), pending === request, request.isCurrent else { return }
        guard let id = PreviewAppPicker.bundleID(at: url) else {
            feedback = "无法读取应用标识。请重新选择应用。"
            return
        }
        if list.contains(id) {
            feedback = "此应用已在例外名单中。"
            expanded = true
            return
        }
        save(id, excluded: true, in: list)
    }

    private func save(_ id: String, excluded: Bool, in list: FitExceptions) {
        guard !defaults.presentationProtected, GeneralPreference.keepWindowsClearOfDock.value(in: defaults) else { return }
        let saved = list.set(id, excluded: excluded, in: defaults)
        exceptions = FitExceptions(defaults)
        expanded = exceptions?.bundleIDs.isEmpty == false
        feedback = saved ? nil : "名单已变更，请核对后重试。"
    }
}

@MainActor
private struct PermissionStatusGroup: View {
    @ObservedObject var status: PermissionStatus

    var body: some View {
        SettingsGroup {
            HStack {
                Text(PermissionStatusText.title).font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                SettingsButton(title: PermissionStatusText.recheck) { status.refresh(recheck: true) }
                    .fixedSize()
            }
            .padding(.vertical, SettingsWindowLayout.rowSpacing)
            ForEach(AssistantPermission.allCases, id: \.self) { permission in
                Divider()
                row(permission)
            }
        }
        .settingsSearchTarget(PermissionStatusText.searchKey)
        .onAppear { status.refresh() }
    }

    private func row(_ permission: AssistantPermission) -> some View {
        let snapshot = status.snapshot
        return VStack(alignment: .leading, spacing: SettingsWindowLayout.labelGap) {
            HStack(spacing: SettingsWindowLayout.iconGap) {
                Text(permission.name).fontWeight(.medium)
                Text(snapshot.report(permission)).font(.callout)
                Spacer()
                SettingsButton(title: PermissionStatusText.settings,
                               label: "打开\(permission.name)系统设置") {
                    status.actions.open(permission)
                }.fixedSize()
            }
            Label(snapshot.result(permission),
                  systemImage: snapshot.confirmed(permission) ? "checkmark.circle" : "info.circle")
                .font(.callout)
            Text(snapshot.guidance(permission)).font(.callout).foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, SettingsWindowLayout.rowSpacing)
    }
}
