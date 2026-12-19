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

// WindowServer can reorder peers. The backdrop must cover only the native Dock, never our icons.
enum DockPanelLevel {
    static let backdrop = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 1)
    static let icons = NSWindow.Level(rawValue: backdrop.rawValue + 1)
    static let preview = NSWindow.Level(rawValue: icons.rawValue + 1)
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
    // One attempt per wake / revalidation. A flapping stream must not reset the budget with a single frame.
    static let recoveryDelays: [UInt64] = [350_000_000, 1_000_000_000]
    static let stableInterval: TimeInterval = 10
    static let wakeGrace: TimeInterval = 1
    static let edgeTolerance: CGFloat = 20
    static let maximumHeightFraction: CGFloat = 0.20
    static let geometryPollInterval: TimeInterval = 0.2
    static let framesPerSecond: Int32 = 15
    static let queueDepth = 3
}

enum TrashMenuConstants {
    static let finderID = "com.apple.finder"
    static let finderURL = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
    static let finderPackage = "FNDR"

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

/// Mirror the four menu options without invoking their permission or window side effects.
struct GeneralPreference {
    let key: String
    let defaultValue: Bool
    let title: String
    let detail: String

    func value(in defaults: UserDefaults) -> Bool {
        defaults.object(forKey: key) as? Bool ?? defaultValue
    }

    static let includePrimaryScreen = Self(
        key: "includePrimaryScreen", defaultValue: false, title: "在系统程序坞所在的屏幕显示副本",
        detail: "即使开启，单独停用的屏幕也不会显示副本。")
    static let openOnClickedDisplay = Self(
        key: "openOnClickedDisplay", defaultValue: false, title: "在点击图标的屏幕打开应用",
        detail: "如果这块屏幕没有该应用的窗口，就将主窗口移过来。")
    static let keepWindowsClearOfDock = Self(
        key: "keepWindowsClearOfDock", defaultValue: true, title: "为程序坞留出空间",
        detail: "自动调整贴边窗口，避免程序坞副本遮住内容。")
    static let showWindowPreviews = Self(
        key: "showWindowPreviews", defaultValue: true, title: "显示窗口预览",
        detail: "将指针停在系统程序坞或副本的应用图标上，查看打开的窗口。")
}

enum SettingsCategory: String, CaseIterable {
    case general = "通用"
    case projects = "最近项目"
    case applications = "应用快捷操作"
    case previews = "窗口预览"
    case privacy = "预览隐私"
    case displays = "显示器与外观"
    case files = "文件与暂存"
    case mouse = "鼠标操作"
    case system = "系统与快捷键"
    case tools = "小工具"

    var icon: (symbol: String, tint: NSColor) {
        switch self {
        case .general: return ("gearshape.fill", .systemGray)
        case .projects: return ("clock.arrow.circlepath", .systemPurple)
        case .applications: return ("square.grid.2x2.fill", .systemIndigo)
        case .previews: return ("macwindow", .systemBlue)
        case .privacy: return ("hand.raised.fill", .systemTeal)
        case .displays: return ("display", .systemBlue)
        case .files: return ("tray.full.fill", .systemOrange)
        case .mouse: return ("computermouse.fill", .systemGray)
        case .system: return ("keyboard", .systemIndigo)
        case .tools: return ("wrench.and.screwdriver.fill", .systemGreen)
        }
    }
}

enum SettingsWindowText {
    static let title = "DockEcho 设置"
    static let navigation = "设置分类"
    static let displaysGroup = "多屏协作"
    static let windowsGroup = "窗口"
    static let projectsGroup = "每个应用的最近项"
    static let projectsHelp = "右键点按副本中的应用图标，查看最近的项目或文件夹。最新的项目排在列表底部，固定项不占名额。"
    static let field = "每个已开启的应用最多显示的最近项"
    static let hint = "设为 0 可隐藏列表并停止读取历史记录。"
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
    static let paneTintOpacity = 0.32
    static let displayIdentifierSuffixLength = 6
    static let groupRadius: CGFloat = 12
    static let rowSpacing: CGFloat = 11
    static let size = NSSize(width: 800, height: 560)
    static let minimumSize = NSSize(width: 680, height: 420)
    static let sidebarWidth: CGFloat = 192
    static let dividerWidth: CGFloat = 1
    static let sidebarTopInset: CGFloat = 44
    static let logoSize: CGFloat = 34
    static let pageTopInset: CGFloat = 48
    static let categoryHeight: CGFloat = 34
    static let iconSize: CGFloat = 22
    static let iconRadius: CGFloat = 6
    static let symbolSize: CGFloat = 12
    static let iconGap: CGFloat = 8
    static let margin: CGFloat = 28
    static let sectionGap: CGFloat = 18
    static let rowInset: CGFloat = 16
    static let controlGap: CGFloat = 20
    static let labelGap: CGFloat = 4
    static let minimumGroupWidth: CGFloat = 348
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
