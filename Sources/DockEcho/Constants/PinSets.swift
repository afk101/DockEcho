import Foundation

enum PinSetDefaults {
    static let key = "copyPinSets.v1"
    static let title = "固定工具集"
    static let system = "跟随系统"
    static let displayTitle = "本屏工具集"
    static let followGlobal = "跟随全局"
    static let newGroup = "新工具集"
    static let systemGroup = "系统固定项"
    static let sourceKey = "persistent-apps"
    static let importTitle = "从系统固定项新建…"
    static let previewWidth: CGFloat = 456
    static let previewHeight: CGFloat = 246
    static let separatorTitle = "在此项前分隔"
    static let separatorKey = "pin-separator"
    static let separatorHint = "分隔线跟随应用，不占编号。每页首项前不画线。"
    static let repairTitle = "重新选择…"
    static let repairKey = "pin-repair"
    static let repairDetailHeight: CGFloat = 220
    static let nameLimit = 100
    static let maximumBytes = 1_048_576
}

enum SystemPinSkip: String {
    case finder = "始终固定在首位"
    case duplicate = "应用或安装位置重复"
    case notApp = "不是应用"
    case unavailable = "无法验证本机安装"
}

enum PinSetIssue: String {
    case damaged = "无法读取工具集。副本跟随系统，原数据已保留。"
    case write = "未能保存，仍使用原设置。请检查写入权限后重试。"
    case invalidName = "请用 1 至 100 个字。组名不能重复、换行或使用“跟随系统”。"
    case application = "请选择可用的本机应用。访达已固定，无需添加。"
    case duplicate = "组内已有这个应用或安装位置。失效项可在原行重新选择。"
    case wrongIdentifier = "应用标识不符。请选择原应用的另一份安装。"
    case changed = "工具集或应用已变化。请核对后重新选择。"
    case systemRead = "无法读取系统固定项。请更新预览后重试。"
    case emptyPins = "没有可加入的应用。请检查系统程序坞后更新预览。"
    case systemChanged = "系统固定项或应用安装已变化。请更新预览并重新确认。"
}
