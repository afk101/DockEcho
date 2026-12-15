import Foundation

enum ShelfFolderDefaults {
    static let key = "copyShelfFolders.v1"
    static let changed = Notification.Name("DockEchoShelfFoldersChanged")
    static let limit = 12
    static let title = "副本常用目录"
    static let enable = "在副本中显示常用目录"
    static let only = "只显示自选目录"
    static let copyTitle = "拖到常用目录可复制文件"
    static let copyPanelTitle = "复制到常用目录"
    static let copyHint = "仅限你添加的目录。拖入本机文件后，始终先确认再复制。保留原件，同名跳过。"
    static let add = "添加文件夹…"
    static let scopeKey = "shelf-folder-scope"
    static let scope = "目录显示范围"
    static let all = "全部副本"
    static let missing = "待重选"
    static let missingHint = "原工具集不可用。目录已隐藏，请重新选择。"
    static let unavailable = "目录已移走、被替换或不可用，请移除后重新添加。"
}
