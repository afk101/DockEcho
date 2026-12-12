import Foundation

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
