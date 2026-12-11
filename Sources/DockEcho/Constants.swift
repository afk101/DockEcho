import Foundation

enum DockBadgeConstants {
    // The Dock exposes this AX attribute, but the SDK does not define a constant for it.
    static let statusLabelAttribute = "AXStatusLabel"
    // Preserve the native digits, including grouped counts and labels such as "99+".
    static let countPattern = #"\A\p{Nd}+(?:[., \u00A0\u202F\u066C]\p{Nd}{3})*\+?\z"#
    static let heightFraction: CGFloat = 0.40
    static let fontFraction: CGFloat = 0.72
    static let horizontalPaddingFraction: CGFloat = 0.20
}

enum PreviewPanelConstants {
    static let cornerRadius: CGFloat = 14
}

enum PreviewSwitchConstants {
    static let motionSlop: CGFloat = 3           // accumulate small steps rather than treating each as a stop
    static let settleInterval: TimeInterval = 0.16
}

enum DockCoverConstants {
    static let supportedScales: Set<CGFloat> = [1, 2]
    static let sidePadding: CGFloat = 20       // includes the measured native shadow; not visible shelf padding
    static let topPadding: CGFloat = 8
    static let geometrySlop: CGFloat = 12
    // One measured 52 pt width increase moves each side by 26 pt. Keep room for it
    // and the small hover drift until the next capture has a complete frame.
    static let handoffSideReserve: CGFloat = 32
    static let handoffTopReserve: CGFloat = 8
    static let firstFrameTimeoutNanoseconds: UInt64 = 2_000_000_000
    static let edgeTolerance: CGFloat = 20
    static let maximumHeightFraction: CGFloat = 0.20
    static let geometryPollInterval: TimeInterval = 0.2
    static let framesPerSecond: Int32 = 15
    static let queueDepth = 3
}

enum VSCodeRecentProjectLimit {
    static let key = "vsCodeRecentProjectLimit"
    static let allowed = 0...7
    static let defaultValue = 5
}

enum SettingsWindowText {
    static let title = "DockEcho 设置"
    static let category = "最近项目"
    static let field = "最多显示的项目数"
    static let hint = "选择 0 项即可关闭项目列表。"
}

enum SettingsWindowLayout {
    static let sidebarWidth: CGFloat = 148
    static let sidebarInset: CGFloat = 12
    static let categoryHeight: CGFloat = 30
    static let iconSize: CGFloat = 16
    static let iconGap: CGFloat = 8
    static let groupWidth: CGFloat = 334
    static let margin: CGFloat = 24
    static let sectionGap: CGFloat = 20
    static let rowInset: CGFloat = 14
    static let labelGap: CGFloat = 4
    static let pickerWidth: CGFloat = 104
}
