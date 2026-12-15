import SwiftUI
import UniformTypeIdentifiers

enum RunningExclusionPicker {
    typealias Choose = (@escaping (URL?) -> Void) -> Void

    @MainActor static func choose(_ finish: @escaping (URL?) -> Void) {
        // 作为设置窗口的附表打开，演示保护会将它与其他含路径的附表一起收起。
        guard let window = NSApp.keyWindow else { finish(nil); return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.canChooseDirectories = false
        panel.resolvesAliases = false
        panel.prompt = "添加"
        panel.message = "选择要在本屏隐藏的应用。同一应用的不同安装共用此设置。"
        panel.beginSheetModal(for: window) { result in finish(result == .OK ? panel.url : nil) }
    }

    static func identifier(at url: URL) -> String? {
        guard FolderLocalIO.isLocal(url),
              let id = try? FolderLocalIO.withoutDownloads({ PreviewAppPicker.bundleID(at: url) }),
              DisplayPreferences.canExcludeRunningApp(id) else { return nil }
        return id
    }
}

struct RunningExclusionSettings: View {
    private typealias Labels = RunningExclusionDefaults
    @AppStorage(PreviewPrivacyKeys.presentation) private var protected = false
    @Binding var profile: DisplayPreferences
    let issue: String?
    let add: () -> Void

    var body: some View {
        if !protected {
            VStack(alignment: .leading, spacing: SettingsWindowLayout.labelGap) {
                HStack {
                    SettingsButton(title: Labels.title, checked: profile.hidesRunningApps) {
                        profile.hidesRunningApps.toggle()
                    }.fixedSize()
                    Spacer()
                    SettingsButton(title: Labels.addTitle, label: Labels.addLabel, action: add)
                        .fixedSize().settingsSearchTarget("add-running-exclusion")
                        .disabled(!profile.hidesRunningApps)
                }
                Text(issue ?? detail)
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.bottom, SettingsWindowLayout.rowSpacing)
            if profile.hidesRunningApps {
                ForEach(profile.excludedRunningAppIDs.sorted(), id: \.self) { id in
                    Divider()
                    row(id)
                }
            }
        }
    }

    private var detail: String {
        if profile.runningItems == .hidden {
            return "名单会保留，只在“镜像全部”和“本屏运行项”下生效。"
        }
        if !profile.hidesRunningApps && !profile.excludedRunningAppIDs.isEmpty {
            return "已暂停，保留了 \(profile.excludedRunningAppIDs.count) 个应用。"
        }
        if profile.hidesRunningApps && profile.excludedRunningAppIDs.isEmpty {
            return "尚未添加应用。添加后，只隐藏本屏未固定的运行图标。"
        }
        return "只隐藏本屏未固定的运行图标。关闭后保留名单。"
    }

    private func row(_ id: String) -> some View {
        let name = PreviewAppPicker.name(id)
        let label = name.map { "\($0)（\(id)）" } ?? id
        return HStack(spacing: SettingsWindowLayout.controlGap) {
            VStack(alignment: .leading, spacing: SettingsWindowLayout.labelGap) {
                Text(name ?? id)
                if name != nil { Text(id).font(.caption).foregroundStyle(.secondary) }
            }
            .lineLimit(1).truncationMode(.middle)
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .help(label)
            SettingsButton(title: "移除", label: "从本屏隐藏名单移除 \(label)") {
                profile.excludedRunningAppIDs.remove(id)
            }.fixedSize()
        }
        .padding(.vertical, SettingsWindowLayout.rowSpacing)
    }
}
