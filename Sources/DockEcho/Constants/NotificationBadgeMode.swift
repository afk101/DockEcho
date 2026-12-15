import Foundation

enum NotificationBadgeMode: String, Codable, CaseIterable {
    case number, dot, hidden

    static let defaultValue = Self.number
    static let defaultIncludeSystemDots = false
    static let title = "本屏通知角标"
    static let detail = "只改副本右上角，需辅助功能权限。演示保护时隐藏。"
    static let searchKey = "display-notification-badge"
    static let aliases = "通知徽标 未读数 数字 仅圆点 红点 隐藏 右上角 badge"
    static let systemDotKey = "display-system-dot"
    static let systemDotTitle = "包括系统圆点"
    static let systemDotDetail = "应用在系统程序坞中只标「\(DockBadgeConstants.systemDot)」时，本屏也显示圆点。"

    var label: String {
        switch self {
        case .number: return "数字"
        case .dot: return "仅圆点"
        case .hidden: return "隐藏"
        }
    }
}

extension DockBadgeConstants {
    static let systemDot = "•"
    static let dotFraction: CGFloat = 0.28
    static let minimumDotDiameter: CGFloat = 6
    static let dotRingFraction: CGFloat = 0.1
}
