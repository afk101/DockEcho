import Foundation

enum FolderPreviewDefaults {
    static let enabled = "showFolderPreviews"
    static let delay = "folderPreviewDelay"
    static let sort = "folderPreviewSort"
    static let showHidden = "folderPreviewShowHidden"

    static let enabledByDefault = false
    static let hiddenByDefault = false
    static let delaySeconds: TimeInterval = 0.3
    static let delays: [TimeInterval] = [0, 0.15, delaySeconds, 0.5, 0.8, 1]
    static let defaultSort = FolderSort.added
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
