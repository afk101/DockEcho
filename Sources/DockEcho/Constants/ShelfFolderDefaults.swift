import Foundation

enum ShelfFolderDefaults {
    static let key = "copyShelfFolders.v1"
    static let changed = Notification.Name("DockEchoShelfFoldersChanged")
    static let limit = 12
    static let title = "副本常用目录"
    static let unavailable = "目录已移走、被替换或不可用，请移除后重新添加。"
}
