import Foundation

/// 只控制本机所有副本的指针提示，不属于六项底板预设或迁移格式。
enum HoverNameMode: String, CaseIterable {
    case original, delayed, off

    static let key = "copyHoverName"
    static let title = "悬停名称"
    static let delay: TimeInterval = 0.25

    var label: String {
        switch self {
        case .original: return "原样"
        case .delayed: return "停留后"
        case .off: return "关闭"
        }
    }

    var detail: String {
        switch self {
        case .original: return "指向图标就显示名称。"
        case .delayed: return "先停留 \(Self.delay) 秒，移到相邻图标时立即换名。"
        case .off: return "只隐藏鼠标提示，预览和键盘浏览不变。"
        }
    }

    static func load(defaults: UserDefaults) -> Self {
        defaults.string(forKey: key).flatMap(Self.init(rawValue:)) ?? .original
    }

    func save(defaults: UserDefaults) {
        if self == .original { defaults.removeObject(forKey: Self.key) }
        else { defaults.set(rawValue, forKey: Self.key) }
    }
}

enum HoverNameStyle {
    static let fontSize: CGFloat = 13
    static let padding = CGSize(width: 10, height: 4)
    static let truncatedWidth = 2 * padding.width + 3 * fontSize // 至少容纳首尾和省略号
    static let bottomGap: CGFloat = 8
    static let sideGap: CGFloat = 10
    static let margin: CGFloat = 4
    static let radius: CGFloat = 8
    static let white: CGFloat = 0.12
    static let opacity: CGFloat = 0.85
    static let shortSample = "访达"
    static let longSample = "城市摄影工作室年度作品精选相册"
}
