import SwiftUI
import UniformTypeIdentifiers

/// Put this page inside the settings detail scroll view, sharing previews.privacy.
struct PreviewPrivacySettingsPage: View {
    @ObservedObject var privacy: PreviewPrivacy
    let chooseApp: () -> URL?
    let appURL: (String) -> URL?
    @State private var selectionError: String?
    @State private var concealedLists: Bool

    init(privacy: PreviewPrivacy,
         chooseApp: @escaping () -> URL? = PreviewAppPicker.choose,
         appURL: @escaping (String) -> URL? = NSWorkspace.shared.urlForApplication(withBundleIdentifier:)) {
        self.privacy = privacy
        self.chooseApp = chooseApp
        self.appURL = appURL
        // The host can replace a scrolled page and exit protection before onReceive is installed.
        _concealedLists = State(initialValue: privacy.presentationProtected)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsWindowLayout.sectionGap) {
            presentation
            if privacy.presentationProtected {
                Text("原有开关和排除规则已保留。关闭保护后，请手动重新打开面板。")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                previewRules
            }
        }
        .onReceive(privacy.invalidated) { selectionError = nil }
        .onReceive(privacy.presentationChanged) { _ in concealedLists = true }
    }

    private var presentation: some View {
        let active = privacy.presentationProtected
        return SettingsGroup {
            SettingsToggle(PreviewPrivacyKeys.presentationTitle,
                           detail: active ? "已开启 · 所有显示器，重启后仍生效。" : "已关闭 · 共享屏幕前可一键开启。",
                           isOn: $privacy.presentationProtected)
            Divider()
            VStack(alignment: .leading, spacing: SettingsWindowLayout.rowSpacing) {
                scope("eye.slash", "收起窗口和文件夹预览、搜索、固定窗口、拖动唤窗、文件暂存和小工具。")
                scope("shield", "隐藏项目与启动组、浏览器资料名和副本角标。停止采样程序坞底图。")
                scope("exclamationmark.circle", "不遮挡系统程序坞或其他应用，也不会停止屏幕共享。")
            }
            .padding(.vertical, SettingsWindowLayout.rowSpacing)
        }
    }

    private func scope(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: SettingsWindowLayout.iconGap) {
            Image(systemName: symbol).frame(width: SettingsWindowLayout.iconSize).accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(.callout).foregroundStyle(.secondary)
    }

    @ViewBuilder private var previewRules: some View {
        SettingsGroup("预览限制") {
            SettingsToggle("暂停所有预览", detail: "停止窗口和文件夹预览。此项不隐藏文件暂存、项目或通知。",
                           isOn: $privacy.paused)
            Divider()
            SettingsToggle(PreviewPrivacyKeys.captureTitle,
                           detail: privacy.noScreenCapture
                               ? "仅显示图标和标题，不申请录屏权限。同屏保留系统程序坞，关闭后恢复原设置。"
                               : "只用图标和标题，暂停缩略图、悬停放大和同屏副本。不更改系统权限。",
                           isOn: $privacy.noScreenCapture)
            Divider()
            SettingsToggle("自动停用镜像屏预览", detail: "只识别 macOS 屏幕镜像。第三方会议软件的独立共享可能无法检测。",
                           isOn: $privacy.hideMirrors)
        }
        if privacy.rules.invalidLists {
            Text("无法读取停用列表。为保护隐私，预览已暂停，原列表不会被覆盖。")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        if concealedLists {
            SettingsButton(title: "查看应用和显示器限制") { concealedLists = false }
        } else {
            applications.disabled(privacy.rules.invalidLists || privacy.titleOnlyApps == nil)
            displays.environment(\.settingsSearchPage, nil)
                .settingsSearchTarget("exclude-screen")
                .disabled(privacy.rules.invalidLists)
        }
    }

    private var applications: some View {
        let request = privacy.presentationRequest()
        return SettingsGroup(PreviewPrivacyKeys.appSection) {
            SettingsRow(PreviewPrivacyKeys.appTitle, detail: appDetail) {
                SettingsButton(title: "添加应用…", action: addApp).fixedSize()
            }
            .settingsSearchTarget("privacy-lists")
            ForEach(privacy.restrictedApps, id: \.self) { id in
                Divider()
                applicationRow(id, request: request)
            }
            Divider()
            VStack(alignment: .leading, spacing: SettingsWindowLayout.rowSpacing) {
                scope("list.bullet", "“仅图标和标题”仍可按标题选窗，不取缩略图和放大图。")
                scope("display", "这里不控制同屏底图。要停止全部取图，请开启“\(PreviewPrivacyKeys.captureTitle)”。")
            }
            .padding(.vertical, SettingsWindowLayout.rowSpacing)
        }
    }

    private var appDetail: String {
        if privacy.titleOnlyApps == nil {
            return "无法读取仅标题名单。已停止所有窗口预览取图，原名单不会被覆盖。"
        }
        return selectionError ?? "添加后先完全排除，连标题也隐藏。选“常规”移出名单。"
    }

    private func applicationRow(_ id: String, request: PresentationRequest) -> some View {
        let url = appURL(id)
        let name = url.map { FileManager.default.displayName(atPath: $0.path) }
        let label = name.map { "\($0)（\(id)）" } ?? id
        let mode = privacy.appMode(for: id)
        let selection = Binding(get: { mode }, set: { value in
            guard request.isCurrent, value != mode, privacy.appMode(for: id) == mode else { return }
            selectionError = nil
            privacy.setAppMode(value, for: id)
        })
        return HStack(spacing: SettingsWindowLayout.iconGap) {
            if let url {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable()
                    .frame(width: SettingsWindowLayout.iconSize, height: SettingsWindowLayout.iconSize)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: SettingsWindowLayout.labelGap) {
                Text(name ?? id)
                if name != nil { Text(id).font(.caption).foregroundStyle(.secondary) }
            }
            .lineLimit(1).truncationMode(.middle)
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .help(label)
            Picker("\(label) 的窗口预览", selection: selection) {
                ForEach(PreviewAppMode.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.menu).labelsHidden().fixedSize()
        }
        .padding(.vertical, SettingsWindowLayout.rowSpacing)
        .environment(\.settingsSearchPage, nil)
    }

    private var displays: some View {
        let connected = privacy.policy().displays
        let disconnected = privacy.rules.excludedDisplays.filter { key in !connected.contains { $0.id == key } }
        return SettingsGroup("按显示器停用") {
            Text("选中的屏幕不显示预览。与它相交的窗口也不会在其他屏幕上预览。")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true).padding(.vertical, SettingsWindowLayout.rowSpacing)
            ForEach(Array(connected.enumerated()), id: \.element.id) { index, screen in
                Divider()
                SettingsToggle("显示器 \(index + 1) · \(screen.name)", detail: detail(screen), isOn: Binding(
                    get: { privacy.rules.excludedDisplays.contains(screen.id) },
                    set: { privacy.excludeDisplay(screen.id, $0) }
                ))
            }
            ForEach(disconnected, id: \.self) { key in
                Divider()
                SettingsRow("已断开 · 重新连接后仍停用", detail: key) {
                    SettingsButton(title: "移除", label: "移除已断开的显示器 \(key)") {
                        privacy.excludeDisplay(key, false)
                    }.fixedSize()
                }
            }
        }
    }

    private func detail(_ display: PreviewPrivacyDisplay) -> String {
        let size = "\(Int(display.frame.width)) × \(Int(display.frame.height)) 点"
        let id = String(display.id.suffix(SettingsWindowLayout.displayIdentifierSuffixLength))
        let auto = privacy.hideMirrors && display.mirrored ? " · 镜像中，已自动停用" : ""
        return "\(size) · 标识 \(id)\(auto)"
    }

    private func addApp() {
        selectionError = nil
        let request = privacy.presentationRequest()
        guard request.isCurrent, let url = chooseApp(), request.isCurrent else { return }
        guard let id = PreviewAppPicker.bundleID(at: url) else {
            selectionError = "无法读取应用标识。请选择有效的应用。"
            return
        }
        if privacy.restrictedApps.contains(id) {
            selectionError = "此应用已在名单中，请直接更改预览方式。"
            return
        }
        privacy.setAppMode(.excluded, for: id)
    }
}

enum PreviewAppPicker {
    static func choose() -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "添加"
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func bundleID(at url: URL) -> String? {
        guard url.isFileURL, url.pathExtension.lowercased() == "app", let bundle = Bundle(url: url),
              bundle.object(forInfoDictionaryKey: "CFBundlePackageType") as? String == "APPL",
              let id = bundle.bundleIdentifier, !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        return id
    }

    static func name(_ id: String) -> String? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        return FileManager.default.displayName(atPath: url.path)
    }
}
