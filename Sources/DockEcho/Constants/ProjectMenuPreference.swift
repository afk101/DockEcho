import Foundation

enum ProjectMenuPreference {
    static let pinningKey = "projectMenuPinning"
    static let pinningDefault = false
    static let recentPrefix = "projectMenuRecents."
    static let pinsPrefix = "pinnedProjects."
    static let cursorID = "com.todesktop.230313mzl4w4u92"
    static let cursorName = "Cursor"
    static let xcodeID = "com.apple.dt.Xcode"
    static let supportedIDs = [VSCodeHistoryLayout.bundleID, cursorID, xcodeID, TrashMenuConstants.finderID]
    static let workspaceExtension = "code-workspace"
    static let xcodeExtensions = ["xcodeproj", "xcworkspace"]
    static let packageManifest = "Package.swift"

    static func recentDefault(for id: String) -> Bool { id == VSCodeHistoryLayout.bundleID }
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
