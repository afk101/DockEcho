import AppKit
import Carbon.HIToolbox

enum ShortcutConstants {
    static let signature: UInt32 = 0x44456368 // DEch
    static let minimumModifiers = 2
    // The physical number row is not contiguous in key-code order.
    static let pinCodes = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
                           kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9].map(UInt16.init)
    static let modifiers: [(flag: NSEvent.ModifierFlags, mask: UInt32, symbol: String)] = [
        (.control, UInt32(controlKey), "⌃"), (.option, UInt32(optionKey), "⌥"),
        (.shift, UInt32(shiftKey), "⇧"), (.command, UInt32(cmdKey), "⌘")
    ]
    static let pinModifiersKey = "shortcutPinModifiers"
    static let pinModifierChoices = modifiers.reduce([UInt32(0)]) { choices, modifier in
        choices + choices.map { $0 | modifier.mask }
    }.filter { $0.nonzeroBitCount >= minimumModifiers }.sorted { $0.nonzeroBitCount < $1.nonzeroBitCount }
    // Physical keys, named consistently even if the input method changes while recording.
    static let keyNames: [Int: String] = [
        kVK_ANSI_A: "A", kVK_ANSI_B: "B", kVK_ANSI_C: "C", kVK_ANSI_D: "D", kVK_ANSI_E: "E",
        kVK_ANSI_F: "F", kVK_ANSI_G: "G", kVK_ANSI_H: "H", kVK_ANSI_I: "I", kVK_ANSI_J: "J",
        kVK_ANSI_K: "K", kVK_ANSI_L: "L", kVK_ANSI_M: "M", kVK_ANSI_N: "N", kVK_ANSI_O: "O",
        kVK_ANSI_P: "P", kVK_ANSI_Q: "Q", kVK_ANSI_R: "R", kVK_ANSI_S: "S", kVK_ANSI_T: "T",
        kVK_ANSI_U: "U", kVK_ANSI_V: "V", kVK_ANSI_W: "W", kVK_ANSI_X: "X", kVK_ANSI_Y: "Y",
        kVK_ANSI_Z: "Z", kVK_ANSI_0: "0", kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3",
        kVK_ANSI_4: "4", kVK_ANSI_5: "5", kVK_ANSI_6: "6", kVK_ANSI_7: "7", kVK_ANSI_8: "8",
        kVK_ANSI_9: "9", kVK_Space: "空格"
    ]
}

enum ShortcutAction: String, CaseIterable {
    case toggleCopies = "shortcutToggleCopies"
    case openFileTray = "shortcutOpenFileTray"
    case openWindowSearch = "shortcutOpenWindowSearch"
    case openWindowPins = "shortcutOpenWindowPins"
    case moveFocusedWindow = "shortcutMoveFocusedWindow"
    case openTools = "shortcutOpenTools"
    case enablePresentationProtection = "shortcutEnablePresentationProtection"
    case browseCopy = "shortcutBrowseCopy"
    case cycleSameScreen = "shortcutCycleSameScreen"
    case previousWindow = "shortcutPreviousWindow"
    case moveWindowLeft = "shortcutMoveWindowLeft"
    case moveWindowRight = "shortcutMoveWindowRight"
    case moveWindowUp = "shortcutMoveWindowUp"
    case moveWindowDown = "shortcutMoveWindowDown"
    case focusLeft = "shortcutFocusDisplayLeft"
    case focusRight = "shortcutFocusDisplayRight"
    case focusUp = "shortcutFocusDisplayUp"
    case focusDown = "shortcutFocusDisplayDown"

    var title: String {
        switch self {
        case .toggleCopies: return "显示或隐藏副本"
        case .openFileTray: return "打开鼠标所在屏的文件暂存"
        case .openWindowSearch: return "搜索窗口"
        case .openWindowPins: return WindowPinDefaults.title
        case .moveFocusedWindow: return "移动当前窗口"
        case .moveWindowLeft: return "向左移动当前窗口"
        case .moveWindowRight: return "向右移动当前窗口"
        case .moveWindowUp: return "向上移动当前窗口"
        case .moveWindowDown: return "向下移动当前窗口"
        case .openTools: return "打开小工具"
        case .enablePresentationProtection: return "开启演示保护"
        case .browseCopy: return "浏览本屏副本"
        case .cycleSameScreen: return "本屏同应用下一窗"
        case .previousWindow: return "切回上一窗口"
        case .focusLeft: return WindowMoveDirection.left.focusTitle
        case .focusRight: return WindowMoveDirection.right.focusTitle
        case .focusUp: return WindowMoveDirection.up.focusTitle
        case .focusDown: return WindowMoveDirection.down.focusTitle
        }
    }
}

extension ShortcutConstants {
    static let displayIDKey = "displayID"
    static let pinIndexKey = "pinIndex"
    static let windowPinShortcutID = "dockecho.settings.window-pin-shortcut"
    static let presentationShortcutKey = "presentation-shortcut"
    static let presentationShortcutHelp = "只能开启保护。请在菜单栏或“预览隐私”中关闭。"
    static let browseKey = "browse-copy-shortcut"
    static let browseHelp = "只浏览指针所在屏的可见副本。用方向键选应用，回车打开，Esc 退出。"
    static let browsePaused = "演示保护期间暂停，保留原快捷键。"
    static let chooseKey = "chooseWindowWithArrows"
    static let chooseByDefault = true
    static let chooseTitle = "用方向键选择窗口"
    static let chooseHelp = "浏览副本时，底栏按 ↑，左栏按 →，右栏按 ←。用 ↑↓ 选窗，回车在原屏切换，Esc 返回图标。"
    static let focusValidationInterval = UInt64(PreviewSwitchConstants.sourceCheckInterval * 1_000_000_000)
    static let focusGroup = "切换焦点到相邻屏幕"
    static let focusHelp = "从当前窗口所在屏出发，不跟随指针，不移动窗口。邻屏只有一个可选窗口时直接切换，多个时用 ↑↓ 选择，回车确认。需要辅助功能权限。"
    static let focusHint = "↑↓ 选择    ↩ 切换    Esc 取消"
    static let cycleKey = "same-screen-cycle-shortcut"
    static let cycleHelp = "只切换前台应用的普通窗口。本屏以当前焦点窗为准，不跟随指针。需要辅助功能权限。"
    static let cycleAliases = "同屏切换窗口 本屏切窗 同应用切窗 当前屏幕 焦点屏 同一应用 同一程序 轮换窗口 下一个窗口 录制 same app next window cycle"
    static let cycleReadbackInterval: UInt64 = 30_000_000 // 30 ms
    static let previousKey = "previous-window-shortcut"
    static let previousHelp = "在 DockEcho 悬停预览中选择“在原屏切换”后，按此键在刚才的两扇窗口间往返。"
    static let previousAliases = "上一窗 上一个窗口 返回前窗 来回切换 两窗 往返 原屏切换 悬停预览 录制 previous window back and forth"
    static let recordingHint = "按住至少两个修饰键（⌃ ⌥ ⇧ ⌘），再按字母、数字或空格。"
    static let saveFailedUnset = "未能保存，快捷键仍未设置。"
    static let saveFailedDisabled = "未能保存，原快捷键仍处于停用状态。"
    static let saveFailedInactive = "未能保存，原快捷键未生效。"
    static let saveFailedActive = "未能保存，仍使用原快捷键。"
}

extension Notification.Name {
    static let dockEchoToggleCopiesRequested = Notification.Name("DockEcho.toggleCopiesRequested")
    static let dockEchoEnablePresentationRequested = Notification.Name("DockEcho.enablePresentationRequested")
    static let dockEchoOpenFileTrayRequested = Notification.Name("DockEcho.openFileTrayRequested")
    static let dockEchoOpenWindowSearchRequested = Notification.Name("DockEcho.openWindowSearchRequested")
    static let dockEchoOpenWindowPinsRequested = Notification.Name("DockEcho.openWindowPinsRequested")
    static let dockEchoMoveFocusedWindowRequested = Notification.Name("DockEcho.moveFocusedWindowRequested")
    static let dockEchoOpenToolsRequested = Notification.Name("DockEcho.openToolsRequested")
    static let dockEchoActivatePinRequested = Notification.Name("DockEcho.activatePinRequested")
    static let dockEchoBrowseCopyRequested = Notification.Name("DockEcho.browseCopyRequested")
    static let dockEchoCycleSameScreenRequested = Notification.Name("DockEcho.cycleSameScreenRequested")
    static let dockEchoAdjacentFocusRequested = Notification.Name("DockEcho.adjacentFocusRequested")
    static let dockEchoPreviousWindowRequested = Notification.Name("DockEcho.previousWindowRequested")
}

extension UserDefaults {
    var chooseWindowWithArrows: Bool {
        object(forKey: ShortcutConstants.chooseKey) as? Bool ?? ShortcutConstants.chooseByDefault
    }
}

enum CopyFocusStyle {
    static let loading = "正在查找窗口…"
    static let empty = "没有可选窗口"
    static let previewsOff = "请先开启窗口预览"
    static let needsAccess = "需要辅助功能权限"
    static let validationInterval: UInt64 = 500_000_000 // 0.5 s while choosing a window
    static let listHelp = "上下方向键选择窗口，回车在原屏切换，Esc 返回图标。"
    static let listHint = "↑↓ 选择窗口     ↩ 在原屏切换     Esc 返回图标"
    static let compactHint = "↑↓ 选窗   ↩ 原屏   Esc 返回"
    static let ring: CGFloat = 2
    static let prominentRing: CGFloat = 3
    static let radiusFraction: CGFloat = 0.23
    static let gap: CGFloat = 8
    static let maxWidth: CGFloat = 240
    static let padding = NSSize(width: 10, height: 4)
}

extension WindowMoveDirection {
    var focusAction: ShortcutAction {
        switch self {
        case .left: return .focusLeft
        case .right: return .focusRight
        case .up: return .focusUp
        case .down: return .focusDown
        }
    }

    var focusSearchKey: String { "focus-display-\(rawValue)-shortcut" }

    var focusAliases: String {
        let side: String
        switch self {
        case .left: side = "左屏 向左切屏"
        case .right: side = "右屏 向右切屏"
        case .up: side = "上屏 向上切屏"
        case .down: side = "下屏 向下切屏"
        }
        return "\(ShortcutConstants.focusGroup) 录制 切换屏幕 邻屏 跨屏切窗 键盘焦点 \(side) focus monitor \(rawValue)"
    }

    var focusTitle: String {
        switch self {
        case .left: return "向左切换焦点"
        case .right: return "向右切换焦点"
        case .up: return "向上切换焦点"
        case .down: return "向下切换焦点"
        }
    }
}
