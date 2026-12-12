import AppKit

enum ToolPreferences {
    static let enabledKey = "toolsEnabled"
    static let clockKey = "toolsClock"
    static let secondsKey = "toolsClockSeconds"
    static let enabled = false
    static let showsClock = true
    static let showsSeconds = false
}

enum ToolLayout {
    static let title = "小工具"
    static let menuTitle = "小工具…"
    static let panelWidth: CGFloat = 410
    static let initialHeight: CGFloat = 112
    static let margin: CGFloat = 16
    static let gap: CGFloat = 12
    static let radius: CGFloat = 14
    static let clockSize: CGFloat = 36
    static let clockScale: CGFloat = 0.62
    static let tintOpacity = 0.09
}
