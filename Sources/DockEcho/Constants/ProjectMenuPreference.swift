import Foundation

enum ProjectMenuPreference {
    static let pinningKey = "projectMenuPinning"
    static let pinningDefault = false
    static let recentPrefix = "projectMenuRecents."
    static let pinsPrefix = "pinnedProjects."
    static let cursorID = AppShortcutConstants.cursor
    static let cursorName = AppShortcutConstants.cursorName
    static let xcodeID = "com.apple.dt.Xcode"

    struct RecentOption: Identifiable {
        let id: String
        let title: String
        let detail: String
    }

    static let recentOptions = [
        RecentOption(id: VSCodeHistoryLayout.bundleID, title: "VS Code 正式版", detail: "读取 VS Code 的文件夹和已保存工作区。"),
        RecentOption(id: cursorID, title: cursorName, detail: "显示 Cursor 向系统登记的文件夹和工作区。"),
        RecentOption(id: xcodeID, title: "Xcode", detail: "显示系统记录的项目、工作区和 Package.swift。"),
        RecentOption(id: TrashMenuConstants.finderID, title: "访达", detail: "显示最近访问过的文件夹。")
    ]
    static let supportedIDs = recentOptions.map(\.id)

    static let workspaceExtension = "code-workspace"
    static let xcodeExtensions = ["xcodeproj", "xcworkspace"]
    static let packageManifest = "Package.swift"

    static func recentDefault(for id: String) -> Bool { id == VSCodeHistoryLayout.bundleID }
}

enum ProjectMenuSettingsText {
    static let recent = "最近项目和目录"
    static let limitHint = "每个应用沿用「最近项目」中的数量上限。设为 0 时，所有应用都不读取历史，仍可显示固定项。"
    static let pins = "固定项"
    static let pinTitle = "允许固定项目和文件夹"
    static let pinDetail = "右键单击应用图标即可添加或取消固定。各应用单独保存，关闭后不清空。"
}

enum ProjectBookmarkLayout {
    static let finderFolders = "FXRecentFolders"
    static let finderBookmark = "file-bookmark"
    static let documents = "Library/Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.ApplicationRecentDocuments"
    static let items = "items"
    static let bookmark = "Bookmark"
    static let maxArchiveBytes = 8 * 1024 * 1024

    // Select a single generation. Never resurrect an obsolete list when the selected one is gone.
    static func archiveExtension(systemMajor: Int) -> String? {
        switch systemMajor {
        case 26: return "sfl4"
        case 13...15: return "sfl3"
        case 12: return "sfl2"
        default: return nil
        }
    }
}
