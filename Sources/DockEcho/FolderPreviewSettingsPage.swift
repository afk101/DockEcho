import SwiftUI

extension UserDefaults {
    var folderTrayAvailable: Bool {
        object(forKey: FolderPreviewDefaults.enabled) as? Bool == true &&
            object(forKey: FolderPreviewDefaults.showTrayButton) as? Bool == true && fileTrayAvailable
    }
}

/// The page edits the same model used to schedule (and dismiss) a hover.
final class FolderPreviewPreferences: ObservableObject {
    private typealias Key = FolderPreviewDefaults
    let defaults: UserDefaults
    var onChange: (() -> Void)?

    @Published var enabled: Bool { didSet { save(enabled, for: Key.enabled) } }
    @Published var delay: TimeInterval { didSet { save(delay, for: Key.delay) } }
    @Published var sort: FolderSort { didSet { save(sort.rawValue, for: Key.sort) } }
    @Published var showHidden: Bool { didSet { save(showHidden, for: Key.showHidden) } }
    @Published var filterCurrentLevel: Bool { didSet { save(filterCurrentLevel, for: Key.filterCurrentLevel) } }
    @Published var filterScope: FolderFilterScope { didSet { save(filterScope.rawValue, for: Key.filterScope) } }
    @Published var browseSubfolders: Bool { didSet { save(browseSubfolders, for: Key.browseSubfolders) } }
    @Published var previewFiles: Bool { didSet { save(previewFiles, for: Key.previewFiles) } }
    @Published var showTrayButton: Bool { didSet { save(showTrayButton, for: Key.showTrayButton) } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        enabled = defaults.object(forKey: Key.enabled) as? Bool ?? Key.enabledByDefault
        showHidden = defaults.object(forKey: Key.showHidden) as? Bool ?? Key.hiddenByDefault
        filterCurrentLevel = defaults.object(forKey: Key.filterCurrentLevel) as? Bool ?? Key.filterByDefault
        filterScope = defaults.string(forKey: Key.filterScope).flatMap(FolderFilterScope.init) ?? Key.defaultFilterScope
        browseSubfolders = defaults.object(forKey: Key.browseSubfolders) as? Bool ?? Key.browseSubfoldersByDefault
        previewFiles = defaults.object(forKey: Key.previewFiles) as? Bool ?? Key.previewFilesByDefault
        showTrayButton = defaults.object(forKey: Key.showTrayButton) as? Bool ?? Key.trayButtonByDefault
        let seconds = defaults.object(forKey: Key.delay) as? TimeInterval
        delay = Key.delays.first { $0 == seconds } ?? Key.delaySeconds
        sort = defaults.string(forKey: Key.sort).flatMap(FolderSort.init) ?? Key.defaultSort
    }

    private func save<Value: Equatable>(_ value: Value, for key: String) {
        defaults.savePreviewValue(value, forKey: key)
        onChange?()
    }
}

struct FolderPreviewSettingsPage: View {
    @ObservedObject var preferences: FolderPreviewPreferences
    let pinSets: PinSetStore
    @AppStorage private var trayEnabled: Bool

    init(preferences: FolderPreviewPreferences, pinSets: PinSetStore) {
        self.preferences = preferences
        self.pinSets = pinSets
        _trayEnabled = AppStorage(wrappedValue: FileTrayConstants.enabledDefault,
                                  FileTrayConstants.enabledKey, store: preferences.defaults)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsWindowLayout.sectionGap) {
            ShelfFolderSettings(pinSets: pinSets)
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
                Divider()
                filterOptions
                Divider()
                SettingsToggle("按空格预览文件", detail: "点列表右上角的键盘按钮，用 ↑ ↓ 选中本地图片或 PDF。按空格预览，再按一次返回列表。",
                               isOn: $preferences.previewFiles)
                Divider()
                SettingsToggle("在列表中浏览子文件夹", detail: "点文件夹右侧的 › 进入，点左上角的 ‹ 返回。用键盘浏览时，按 → 进入、← 返回。仅限起始文件夹内的本机内容。",
                               isOn: $preferences.browseSubfolders)
                Divider()
                SettingsToggle(FolderTrayAction.setting.title,
                               detail: trayEnabled ? "点文件旁的 ＋，或选中文件后按 \(FolderTrayAction.shortcut)。只暂存原件的引用，不会打开暂存窗口。"
                                   : "请先开启上方的“在副本中显示文件暂存”。",
                               isOn: $preferences.showTrayButton)
                    .disabled(!trayEnabled)
            }
            .disabled(!preferences.enabled)
        }
        .pickerStyle(.menu)
        .labelsHidden()
    }

    private var filterOptions: some View {
        let toggle = FolderFilterSettings.toggle, scope = FolderFilterSettings.scope
        return Group {
            SettingsToggle(toggle.title, detail: "点键盘按钮后按 ⌘F，用空格分隔多个词，按 ↓ 选择。只查本机当前列表，不保存关键词。",
                           isOn: $preferences.filterCurrentLevel)
                .settingsSearchTarget(toggle.key)
            Divider()
            SettingsRow(scope.title) {
                Picker(scope.title, selection: $preferences.filterScope) {
                    ForEach(FolderFilterScope.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            }
            .settingsSearchTarget(scope.key)
            .disabled(!preferences.filterCurrentLevel)
        }
        .environment(\.settingsSearchPage, nil)
    }
}
