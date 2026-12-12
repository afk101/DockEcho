import SwiftUI

/// The page edits the same model used to schedule (and dismiss) a hover.
final class FolderPreviewPreferences: ObservableObject {
    private typealias Key = FolderPreviewDefaults
    private let defaults: UserDefaults
    var onChange: (() -> Void)?

    @Published var enabled: Bool { didSet { save(enabled, for: Key.enabled) } }
    @Published var delay: TimeInterval { didSet { save(delay, for: Key.delay) } }
    @Published var sort: FolderSort { didSet { save(sort.rawValue, for: Key.sort) } }
    @Published var showHidden: Bool { didSet { save(showHidden, for: Key.showHidden) } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        enabled = defaults.object(forKey: Key.enabled) as? Bool ?? Key.enabledByDefault
        showHidden = defaults.object(forKey: Key.showHidden) as? Bool ?? Key.hiddenByDefault
        let seconds = defaults.object(forKey: Key.delay) as? TimeInterval
        delay = Key.delays.first { $0 == seconds } ?? Key.delaySeconds
        sort = defaults.string(forKey: Key.sort).flatMap(FolderSort.init) ?? Key.defaultSort
    }

    private func save(_ value: Any, for key: String) {
        defaults.set(value, forKey: key)
        onChange?()
    }
}

struct FolderPreviewSettingsPage: View {
    @ObservedObject var preferences: FolderPreviewPreferences

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsWindowLayout.sectionGap) {
            SettingsGroup {
                SettingsToggle("悬停时浏览文件夹", detail: "指向程序坞副本上的固定文件夹时显示。单击图标仍在访达中打开。",
                               isOn: $preferences.enabled)
                Divider()
                SettingsRow("显示延迟") {
                    Picker("显示延迟", selection: $preferences.delay) {
                        ForEach(FolderPreviewDefaults.delays, id: \.self) { delay in
                            Text(delay == 0 ? "立即" : "\(delay.formatted()) 秒").tag(delay)
                        }
                    }
                }
                .disabled(!preferences.enabled)
            }
            SettingsGroup("文件列表") {
                SettingsRow("排序方式", detail: preferences.sort == .name ? "按名称自然排序。" : "最新的项目排在前面。") {
                    Picker("排序方式", selection: $preferences.sort) {
                        ForEach(FolderSort.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                }
                Divider()
                SettingsToggle("显示隐藏文件", isOn: $preferences.showHidden)
            }
            .disabled(!preferences.enabled)
        }
        .pickerStyle(.menu)
        .labelsHidden()
    }
}
