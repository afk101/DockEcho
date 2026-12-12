import AppKit

enum ToolPreferences {
    static let enabledKey = "toolsEnabled"
    static let clockKey = "toolsClock"
    static let secondsKey = "toolsClockSeconds"
    static let showsClock = true
}

enum ToolLayout {
    static let title = "小工具"
    static let menuTitle = "小工具…"
    static let panelWidth: CGFloat = 410
    static let margin: CGFloat = 16
    static let gap: CGFloat = 12
    static let radius: CGFloat = 14
    static let clockSize: CGFloat = 36
    static let locale = Locale(identifier: "zh_CN")
}
