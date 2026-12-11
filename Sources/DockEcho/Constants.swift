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
