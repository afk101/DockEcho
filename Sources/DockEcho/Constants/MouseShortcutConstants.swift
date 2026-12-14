import Foundation

enum MouseGesture: String, CaseIterable {
    case click = "mouseClickAction"
    case activeClick = "mouseActiveClickAction"
    case doubleClick = "mouseDoubleClickAction"
    case middleClick = "mouseMiddleClickAction"
    case optionClick = "mouseOptionClickAction"
    case commandClick = "mouseCommandClickAction"
    case scrollUp = "mouseScrollUpAction"
    case scrollDown = "mouseScrollDownAction"

    var defaultAction: MouseAction { self == .click ? .activate : .off }

    func action(in defaults: UserDefaults) -> MouseAction {
        defaults.string(forKey: rawValue).flatMap(MouseAction.init(rawValue:)) ?? defaultAction
    }
}

enum MouseAction: String, CaseIterable {
    case off, activate, toggleMinimize, newWindow, maximize, originalScreen, reveal, previousWindow, nextWindow
}

enum MouseShortcutConstants {
    static let title = "副本中的应用图标"
    static let chooseKey = "chooseWindowOnClick"
    static let chooseTitle = "有多个窗口时先选"
    static let chooseDetail = "需开启“显示窗口预览”。单击设为“按原方式打开”时，选中的窗口在原屏打开。"
    static let chooseHeader = "选择窗口"
    static let wheelTitle = "滚轮与触控板"
    static let middleButton = 2
    static let scrollPause: TimeInterval = 0.16
    static let focusSettle: TimeInterval = 0.3
}

extension UserDefaults {
    var chooseWindowOnClick: Bool { object(forKey: MouseShortcutConstants.chooseKey) as? Bool ?? false }
}

extension MouseGesture {
    var title: String {
        switch self {
        case .click: return "单击"
        case .activeClick: return "再次单击前台应用"
        case .doubleClick: return "双击"
        case .middleClick: return "中键单击"
        case .optionClick: return "Option + 单击"
        case .commandClick: return "Command + 单击"
        case .scrollUp: return "向上滚动"
        case .scrollDown: return "向下滚动"
        }
    }

    var detail: String? {
        switch self {
        case .activeClick: return "选择“最小化或恢复”后，再点一次可恢复同一窗口。"
        case .doubleClick: return "关闭时，单击立即执行。"
        case .middleClick: return "仅部分应用支持新建窗口。"
        case .commandClick: return "同时按住 Option 时，优先执行已设置的 Command 操作。"
        case .scrollDown: return "连续滑动只响应一次，忽略惯性滚动。"
        default: return nil
        }
    }
}

extension MouseAction {
    var title: String {
        switch self {
        case .off: return "关闭"
        case .activate: return "按原方式打开"
        case .toggleMinimize: return "最小化或恢复"
        case .newWindow: return "新建窗口"
        case .maximize: return "在原屏最大化"
        case .originalScreen: return "在原屏激活"
        case .reveal: return "在访达中显示"
        case .previousWindow: return "上一个窗口"
        case .nextWindow: return "下一个窗口"
        }
    }
}
