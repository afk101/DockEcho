import AppKit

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
    static let sourceCheckInterval: TimeInterval = 0.2
    static let closeCheckDelay: TimeInterval = 0.6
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

enum TrashMenuConstants {
    static let finderID = "com.apple.finder"

    // 直接使用系统程序坞的菜单译名；未找到资源时仍可显示英文菜单。
    private static let strings: Bundle? = {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.dock"),
              let dock = Bundle(url: url),
              let language = Bundle.preferredLocalizations(from: dock.localizations,
                  forPreferences: Locale.preferredLanguages).first,
              let localized = dock.url(forResource: language, withExtension: "lproj") else { return nil }
        return Bundle(url: localized)
    }()
    static let open = strings?.localizedString(forKey: "OPEN", value: "Open", table: "DockMenus") ?? "Open"
    static let empty = strings?.localizedString(forKey: "EMPTY_TRASH", value: "Empty Trash", table: "DockMenus")
        ?? "Empty Trash"
}

enum VSCodeRecentProjectLimit {
    static let key = "vsCodeRecentProjectLimit"
    static let allowed = 0...500
    static let presets = Array(0...7) + [10, 15, 20]
    static let customTag = -1
    static let defaultValue = 5
}

enum SettingsWindowText {
    static let title = "DockEcho 设置"
    static let category = "最近项目"
    static let field = "最多显示的项目数"
    static let hint = "选择 0 项即可关闭项目列表。"
    static let custom = "自定义数量"
    static let range = "\(VSCodeRecentProjectLimit.allowed.lowerBound)–\(VSCodeRecentProjectLimit.allowed.upperBound)"
    static let customHelp = "输入 \(range) 的整数，按回车或移开焦点后自动保存。"
}

enum SettingsWindowFont {
    // Use three system text sizes. Weight and semantic color distinguish roles within each size.
    static let title = NSFont.systemFont(
        ofSize: NSFont.preferredFont(forTextStyle: .title2).pointSize, weight: .semibold)
    static let value = NSFont.preferredFont(forTextStyle: .title3)
    static let label = NSFont.systemFont(ofSize: value.pointSize, weight: .medium)
    static let supporting = NSFont.preferredFont(forTextStyle: .body)
}

enum SettingsWindowLayout {
    static let displayIdentifierSuffixLength = 6
    static let groupRadius: CGFloat = 12
    static let rowSpacing: CGFloat = 11
    static let sidebarWidth: CGFloat = 148
    static let sidebarTopInset: CGFloat = 8
    static let categoryHeight: CGFloat = 30
    static let iconSize: CGFloat = 16
    static let iconGap: CGFloat = 8
    static let minimumGroupWidth: CGFloat = 348
    static let margin: CGFloat = 24
    static let sectionGap: CGFloat = 20
    static let rowInset: CGFloat = 16
    static let controlGap: CGFloat = 20
    static let labelGap: CGFloat = 4
    static let minimumPickerWidth: CGFloat = 108
}

enum VSCodeHistoryLayout {
    static let bundleID = "com.microsoft.VSCode"
    static let legacyMinors = 100...117
    static let sharedMinors = 118...121
    static let portableDirectory = "code-portable-data"
    static let sharedDatabase = "sharedStorage/state.vscdb"
    static let legacyDatabase = "User/globalStorage/state.vscdb"
    static let historyKey = "history.recentlyOpenedPathsList"
}
