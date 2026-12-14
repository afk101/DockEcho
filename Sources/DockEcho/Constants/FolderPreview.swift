import Foundation

enum FolderPreviewDefaults {
    static let enabled = "showFolderPreviews"
    static let delay = "folderPreviewDelay"
    static let sort = "folderPreviewSort"
    static let showHidden = "folderPreviewShowHidden"
    static let previewFiles = "folderPreviewFilesWithSpace"
    static let filterCurrentLevel = "folderPreviewFilterCurrentLevel"
    static let filterScope = "folderPreviewFilterScope"
    static let browseSubfolders = "folderPreviewBrowseSubfolders"
    static let showTrayButton = "folderPreviewShowTrayButton"

    static let enabledByDefault = false
    static let hiddenByDefault = false
    static let previewFilesByDefault = false
    static let filterByDefault = false
    static let defaultFilterScope = FolderFilterScope.fullName
    static let browseSubfoldersByDefault = false
    static let trayButtonByDefault = false
    static let delaySeconds: TimeInterval = 0.3
    static let delays: [TimeInterval] = [0, 0.15, delaySeconds, 0.5, 0.8, 1]
    static let defaultSort = FolderSort.added
}

enum FolderPreviewCache {
    static let lifetime: TimeInterval = 1
    static let folders = 4
    static let maximumItems = 2_000
}

enum FolderPanelMetrics {
    static let margin: CGFloat = 8
    static let width: CGFloat = 332
    static let minimumWidth: CGFloat = 176
    static let header: CGFloat = 54
    static let filterBar: CGFloat = 36
    static let row: CGFloat = 36
    static let visibleRows = 11
    static let padding: CGFloat = 8
    static let icon: CGFloat = 22
    static let button: CGFloat = 26
    static let caption: CGFloat = 16
    static let title: CGFloat = 20
    static let dragThreshold: CGFloat = 4
    static let trackingInterval: TimeInterval = 1 / 30
    static let dismissDelay: TimeInterval = 0.25
}

enum FolderSort: String, CaseIterable {
    case added, modified, name

    var title: String {
        switch self {
        case .added: return "添加日期"
        case .modified: return "修改日期"
        case .name: return "名称"
        }
    }
}

enum FolderFileLimits {
    static let extensions: Set<String> = [
        "png", "jpg", "jpeg", "heic", "heif", "tif", "tiff", "gif", "bmp", "webp", "pdf"
    ]
    static let maximumBytes = 64 * 1_024 * 1_024
    static let maximumPixels = 100_000_000
    static let renderedEdge = 2_048
}

enum FolderFileLayout {
    static let width: CGFloat = 520
    static let header: CGFloat = 60
    static let pageNumberWidth: CGFloat = 70
    static let maximumZoom: CGFloat = 4
    static let zoomStep: CGFloat = 1.5
    static let refreshInterval: TimeInterval = 0.5
}

enum FolderFilterScope: String, CaseIterable {
    case fullName, stem

    var title: String {
        switch self {
        case .fullName: return "名称包含扩展名"
        case .stem: return "名称不含扩展名"
        }
    }
}

enum FolderFilterLimits {
    static let immediateItems = 2_000
}

enum FolderFilterSettings {
    static let toggle = SettingsSearchItem(key: "folder-filter", category: .files, section: "文件列表",
        title: "筛选本层", aliases: "文件夹快览 过滤 当前目录 文件名 查找 搜索 ⌘F", parent: "folders")
    static let scope = SettingsSearchItem(key: "folder-filter-scope", category: .files, section: "文件列表",
        title: "筛选范围", aliases: "文件夹 本层 名称 扩展名 后缀", parent: toggle.key)
}

enum FolderTrayAction {
    static let setting = SettingsSearchItem(key: "folder-tray", category: .files, section: "文件列表",
        title: "显示加入暂存按钮", aliases: "文件夹快览 加号 文件暂存 添加 收集 ⌃T Control T", parent: "folders")
    static let shortcut = "⌃T"
    static let symbol = "plus.circle"
    static let addedSymbol = "checkmark.circle.fill"
}
