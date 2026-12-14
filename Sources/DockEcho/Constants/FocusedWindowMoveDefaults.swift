import Foundation

enum FocusedWindowMoveDefaults {
    static let target = "focusedWindowMoveTarget"
    static let shrink = "focusedWindowMoveShrink"
    static let shrinkByDefault = false
    static let selectionLifetime: TimeInterval = 1

    static let shortcutKey = "focused-window-shortcut"
    static let targetKey = "focused-window-target"
    static let fitKey = "focused-window-fit"
    static let shortcutAliases = "录制 焦点窗口 跨屏移窗 快速移窗 move focused window"
    static let targetAliases = "下一屏 指针所在屏 鼠标屏 切换屏幕 next display pointer"
    static let fitAliases = "放不下 跳过 必要时缩小 保持大小 shrink to fit"
    static let targetTitle = "目标屏幕"
    static let fitTitle = "窗口放不下时"
    static let targetLabel = "移动当前窗口的目标屏幕"
    static let fitLabel = "移动当前窗口时放不下的处理方式"
    static let help = "移动正在使用的普通窗口。需要辅助功能权限，撤销沿用“通用”中的跨屏移动设置。"
    static let pausedHelp = "预览隐私限制生效时，暂停此快捷键并保留原设置。"
    static let nextHelp = "两屏时来回切换，多屏时按屏幕位置循环。"
    static let pointerHelp = "以按键时的指针位置为准。同屏时不移动。"
    static let directionTitle = "移到相邻屏幕"
    static let directionHelp = "从当前窗口所在屏出发，不跟随指针。没有明确的相邻屏时不移动。"
}

enum FocusedWindowTarget: String {
    case next, pointer
}

/// 独立的快捷键，不是“目标屏幕”中可持久化的选项。
enum WindowMoveDirection: String, CaseIterable {
    case left, right, up, down

    var action: ShortcutAction {
        switch self {
        case .left: return .moveWindowLeft
        case .right: return .moveWindowRight
        case .up: return .moveWindowUp
        case .down: return .moveWindowDown
        }
    }

    var searchKey: String { "focused-window-\(rawValue)-shortcut" }

    var aliases: String {
        let side: String
        switch self {
        case .left: side = "向左移窗 移到左屏 左侧屏幕"
        case .right: side = "向右移窗 移到右屏 右侧屏幕"
        case .up: side = "向上移窗 移到上屏 上方屏幕"
        case .down: side = "向下移窗 移到下屏 下方屏幕"
        }
        return "录制 跨屏 按方向 移到相邻屏幕 \(side) move window \(rawValue) display"
    }
}

extension UserDefaults {
    var focusedWindowTarget: FocusedWindowTarget {
        string(forKey: FocusedWindowMoveDefaults.target).flatMap(FocusedWindowTarget.init(rawValue:)) ?? .next
    }

    var focusedWindowShrink: Bool {
        object(forKey: FocusedWindowMoveDefaults.shrink) as? Bool ?? FocusedWindowMoveDefaults.shrinkByDefault
    }
}
