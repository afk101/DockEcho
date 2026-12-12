import SwiftUI
import UniformTypeIdentifiers

/// Put this page inside the settings detail scroll view, sharing previews.privacy.
struct PreviewPrivacySettingsPage: View {
    @ObservedObject var privacy: PreviewPrivacy
    var chooseApp: () -> URL? = PreviewAppPicker.choose
    var appName: (String) -> String? = PreviewAppPicker.name
    @State private var selectionError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsWindowLayout.sectionGap) {
            SettingsGroup("隐私模式") {
                SettingsToggle("暂停所有预览", detail: "立即收起窗口和文件夹预览，停止请求截图和读取列表。恢复后仍保留下方限制。",
                               isOn: $privacy.paused)
                Divider()
                SettingsToggle("自动停用镜像屏预览", detail: "只识别 macOS 屏幕镜像。第三方会议软件的独立共享可能无法检测。",
                               isOn: $privacy.hideMirrors)
            }
            if privacy.rules.invalidLists {
                Text("无法读取停用列表。为保护隐私，预览已暂停，原列表不会被覆盖。")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            applications.disabled(privacy.rules.invalidLists)
                .onReceive(privacy.invalidated) { selectionError = nil }
            displays.disabled(privacy.rules.invalidLists)
        }
    }

    private var applications: some View {
        SettingsGroup("按应用停用") {
            SettingsRow("不显示所选应用的窗口", detail: selectionError ?? "在所有显示器上生效。") {
                PrivacyButton(title: "添加应用…", action: addApp).fixedSize()
            }
            ForEach(privacy.rules.excludedApps, id: \.self) { id in
                let name = appName(id)
                Divider()
                SettingsRow(name ?? id, detail: name == nil ? nil : id) {
                    PrivacyButton(title: "移除", label: "从停用列表移除 \(name ?? id)") {
                        privacy.excludeApp(id, false)
                    }.fixedSize()
                }
            }
        }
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
                    PrivacyButton(title: "移除", label: "移除已断开的显示器 \(key)") {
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
        guard let url = chooseApp() else { return }
        guard let id = PreviewAppPicker.bundleID(at: url) else {
            selectionError = "无法读取应用标识。请选择有效的应用。"
            return
        }
        if privacy.rules.excludedApps.contains(id) {
            selectionError = "此应用已在停用列表中。"
            return
        }
        privacy.excludeApp(id, true)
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

/// Keep the action and its accessibility label on the same native control.
private struct PrivacyButton: NSViewRepresentable {
    let title: String
    var label: String?
    let action: () -> Void

    final class Coordinator: NSObject {
        var action: (() -> Void)?
        @objc func press() { action?() }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSButton {
        NSButton(title: title, target: context.coordinator, action: #selector(Coordinator.press))
    }

    func updateNSView(_ button: NSButton, context: Context) {
        button.title = title
        button.isEnabled = context.environment.isEnabled
        button.setAccessibilityLabel(label ?? title)
        context.coordinator.action = action
    }
}
