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
}

enum FocusedWindowTarget: String {
    case next, pointer
}

extension UserDefaults {
    var focusedWindowTarget: FocusedWindowTarget {
        string(forKey: FocusedWindowMoveDefaults.target).flatMap(FocusedWindowTarget.init(rawValue:)) ?? .next
    }

    var focusedWindowShrink: Bool {
        object(forKey: FocusedWindowMoveDefaults.shrink) as? Bool ?? FocusedWindowMoveDefaults.shrinkByDefault
    }
}
