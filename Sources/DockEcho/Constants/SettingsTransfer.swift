import Foundation

enum TransferFormat {
    static let signature = "DockEcho"
    static let version = 1
    static let maximumBytes = 16 * 1024
    static let chunkSize = 4096
    static let fileName = "DockEcho-设置.json"
    static let theme = "theme"
    static let opacity = "opacity"
    static let radius = "cornerRadius"
    static let counts = "showsWindowCounts"

    // New gestures and shortcuts must be reviewed before joining this file format.
    static let gestures: [MouseGesture] = [.click, .activeClick, .doubleClick, .middleClick, .optionClick,
                                            .commandClick, .scrollUp, .scrollDown]
    static let shortcuts: [ShortcutAction] = [.toggleCopies, .openFileTray, .openWindowSearch]
}

enum TransferError: String, Error {
    case invalid = "文件损坏或设置值无效。请重新导出。"
    case version = "不支持此文件版本。请使用相同版本的 DockEcho。"
    case field = "文件含未知或重复的设置。请检查文件来源。"
    case oversized = "文件超过 16 KiB。请使用 DockEcho 导出的设置文件。"
    case local = "请选择本机已下载的普通文件，不要选择链接。"
    case save = "未能保存。请在本机选择可写目录，并使用新文件名。"
}

enum TransferResult: String {
    case applied = "已应用"
    case unchanged = "跳过 · 与本机相同"
    case notSelected = "跳过 · 未选择"
    case stale = "跳过 · 本机设置已改变，请重新预览"
    case conflict = "跳过 · 快捷键冲突，保留原设置"
    case inactive = "跳过 · 对应功能未开启，保留原设置"
    case unavailable = "失败 · 无法注册，保留原快捷键"
    case failed = "失败 · 写入后未能核实，请检查本机设置"
}

enum TransferGroup: String, CaseIterable {
    case appearance = "副本外观"
    case gestures = "鼠标操作"
    case windows = "窗口预览"
    case files = "文件与拖动"
    case shortcuts = "全局快捷键"
}
