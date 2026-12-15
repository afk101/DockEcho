import Foundation

enum PinOrderStyle {
    static let title = "整理工具集"
    static let help = "拖动本页固定应用，松手保存。共用这组的屏幕和数字键会同步。"
    static let scope = "共用这组的屏幕和数字键同步 · Esc 退出"
    static let hint = "拖动固定项，松手保存"
    static let done = "完成"
    static let failed = "未能保存，仍按原顺序"
    static let maxWidth: CGFloat = 350
    static let ghostAlpha: CGFloat = 0.55
    static let lineWidth: CGFloat = 4
    static let dragSlop: CGFloat = 4
}
