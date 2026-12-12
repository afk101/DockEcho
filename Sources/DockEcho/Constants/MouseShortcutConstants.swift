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
    static let middleButton = 2
    static let scrollPause: TimeInterval = 0.16
    static let focusSettle: TimeInterval = 0.3
}
