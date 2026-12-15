import AppKit

enum WindowCountConstants {
    static let minimumSize = CGSize(width: 60, height: 40)
    static let largestCount = 99
    static let heightFraction: CGFloat = 0.43
    static let fontFraction: CGFloat = 0.68
    static let ringFraction: CGFloat = 0.055
    static let pillWhite: CGFloat = 0.12
}

enum ShelfOverlapConstants {
    static let minimumConfirmation: TimeInterval = 0.25
    static let sampleLifetime: TimeInterval = 2.5
    static let fadeDuration: TimeInterval = 0.14
    static let dockBundleID = "com.apple.dock"
}

enum DisplayPreferenceConstants {
    static let keyPrefix = "displaySettings."
    static let defaultEnabled = true
    static let defaultHideOnOverlap = false
    static let defaultHideInFullScreen = false
    static let fullScreenSampleLifetime: TimeInterval = 2.5
    static let fullScreenKey = "native-full-screen"
    static let fullScreenTitle = "原生全屏时收起副本"
    static let fullScreenDetail = "仅响应本屏的 macOS 原生全屏。放大或平铺窗口不触发。需要辅助功能权限。"
    static let fullScreenTemporary = "无法确认本屏的固定标识，请选择其他显示器。"
    static let defaultRunningItems = RunningItemMode.mirror
    static let hideUnpinnedTitle = "隐藏未固定"
    static let runningMenuTitle = "全部运行应用"
    static let runningMenuIcon = NSSize(width: 16, height: 16)
    static let defaultTheme = DockAppearance.Theme.system
    static let defaultShowsWindowCounts = false
    static let iconSizes: ClosedRange<CGFloat> = 16...128
    static let preferredFitLimit: CGFloat = 24
    static let fitReserve: CGFloat = 40
    static let fitStep: CGFloat = 2
    static let fineFitStep: CGFloat = 1
    static let appearanceKey = "dockAppearance"
    static let opacity: ClosedRange<CGFloat> = 0...1
    static let defaultOpacity: CGFloat = 1
    static let cornerRadii: ClosedRange<CGFloat> = 0...36
    static let tintOpacity: CGFloat = 0.72
    static let indicatorOpacity: CGFloat = 0.85
    static let controlWidth: CGFloat = 224
    static let displayPickerWidth: CGFloat = 136
    static let displayPickerTitle = "选择显示器"
    static let copySettingsTitle = "设置此屏副本…"
    static let copySettingsUnavailable = "无法确认这块屏幕。请检查连接后重新打开菜单。"
    static let disconnected = "原屏幕已断开"
    static let percentWidth: CGFloat = 46
    static let didChange = Notification.Name("DockEchoDisplaySettingsDidChange")
}

/// 只包含可以展示给用户的状态，不附带设备、窗口或采样数据。
enum CopyStatus: Equatable {
    case shown, hiddenAll, disabled, native, nativeOverlap, nativeFullScreen, fallback
    case automatic(DockOrientation), overlap(DockOrientation)
    case waiting, restricted, noScreenCapture, unsupported, unknown
    case interrupted, retry, stopped, accessUnavailable

    static let searchKey = "copy-status"
    static let title = "副本状态"
    static let retryTitle = "仅重试本屏"
    static let menuTitle = "查看副本状态…"

    var text: (state: String, hint: String) {
        switch self {
        case .shown: return ("已显示", "可直接使用这块屏幕上的副本。")
        case .hiddenAll: return ("全部已隐藏", "在下方关闭“暂时隐藏所有副本”。")
        case .disabled: return ("本屏未启用", "在下方打开“在此屏幕显示副本”。")
        case .native: return ("系统程序坞优先", "可在“通用”开启同屏副本。")
        case .nativeOverlap: return ("系统程序坞优先", "同屏显示需关闭“窗口重叠时隐藏”。")
        case .nativeFullScreen: return ("原生全屏时已收起", "退出全屏后按本屏原有设置显示。")
        case .fallback: return ("位置待确认", "暂为系统程序坞保留主屏。请稍后再看。")
        case .automatic(let edge): return ("自动隐藏", "在屏幕\(edgeName(edge))靠近副本处停留可唤出。")
        case .overlap(let edge): return ("重叠时已收起", "移开窗口或指向屏幕\(edgeName(edge))靠近副本的位置。")
        case .waiting: return ("正在等待同屏底板", "底板就绪前请使用系统程序坞。")
        case .interrupted: return ("同屏底板已中断", "唤醒或重连后会自动重试。")
        case .retry: return ("自动恢复已暂停", "暂用系统程序坞。")
        case .stopped: return ("同屏底板已停止", "从菜单选 Refresh Dock 可恢复。")
        case .accessUnavailable: return ("同屏底板已停止", "请检查屏幕录制权限。")
        case .noScreenCapture: return ("系统程序坞优先", "你已在“预览隐私”开启“不采集屏幕画面”。")
        case .restricted: return ("同屏底板已暂停", "请检查“预览隐私”中的限制。")
        case .unsupported: return ("不支持同屏底板", "可在其他屏幕上使用副本。")
        case .unknown: return ("待确认", "稍后再看，或从菜单选择 Refresh Dock。")
        }
    }

    private func edgeName(_ edge: DockOrientation) -> String {
        switch edge {
        case .bottom: return "底边"
        case .left: return "左边缘"
        case .right: return "右边缘"
        }
    }
}

enum RecentAppMode: String, Codable {
    case system, hidden

    static let title = "最近应用"
    static let searchKey = "display-recent-apps"
}

enum DockAlignment: String, CaseIterable, Codable {
    case start, center, end

    static let title = "对齐"
    static let searchKey = "dock-alignment"

    func label(on edge: DockOrientation) -> String {
        switch self {
        case .start: return edge == .bottom ? "左" : "上"
        case .center: return "中"
        case .end: return edge == .bottom ? "右" : "下"
        }
    }

    /// 主轴方向与图标顺序一致：从左到右，或从上到下。
    func offset(in spare: CGFloat) -> CGFloat {
        switch self {
        case .start: return 0
        case .center: return spare / 2
        case .end: return spare
        }
    }
}

enum DockEdgeDistance {
    static let title = "距屏边"
    static let searchKey = "dock-edge-distance"
    static let points = 0...16
    static let initial = 4
}

enum DockRevealDelay: String, CaseIterable, Codable {
    case system, immediate, ms300

    static let title = "出现延迟"
    static let searchKey = "reveal-delay"

    var label: String {
        switch self {
        case .system: "跟随系统"
        case .immediate: "立即"
        case .ms300: "0.3 秒"
        }
    }

    func seconds(system: TimeInterval) -> TimeInterval {
        switch self {
        case .system: system
        case .immediate: 0
        case .ms300: 0.3
        }
    }
}

enum DockSeamDwell: String, CaseIterable, Codable {
    case ms100, ms150, ms300

    static let defaultEnabled = true
    static let initial = Self.ms150
    static let protectionTitle = "减少跨屏误触"
    static let protectionKey = "seam-protection"
    static let title = "接缝最短停留时间"
    static let searchKey = "seam-dwell"

    var label: String { "\(seconds) 秒" }

    func effectiveDelay(_ reveal: TimeInterval) -> TimeInterval { max(reveal, seconds) }

    var seconds: TimeInterval {
        switch self {
        case .ms100: 0.1
        case .ms150: 0.15
        case .ms300: 0.3
        }
    }
}

enum DockRetractDelay: String, CaseIterable, Codable {
    case ms150, ms400, ms800

    static let title = "收起延迟"
    static let searchKey = "retract-delay"

    var label: String { "\(seconds) 秒" }

    var seconds: TimeInterval {
        switch self {
        case .ms150: 0.15
        case .ms400: 0.4
        case .ms800: 0.8
        }
    }
}

enum DockMagnification: String, CaseIterable, Codable {
    case system, off, custom

    static let title = "悬停放大"
    static let factorTitle = "放大倍数"
    static let searchKey = "icon-magnification"
    static let factorKey = "magnification-factor"
    static let percents = 110...200
    static let step = 5
    static let defaultPercent = 135

    var label: String {
        switch self {
        case .system: return "跟随系统"
        case .off: return "关闭"
        case .custom: return "自定"
        }
    }
}

enum DockIconSpacing: String, CaseIterable, Codable {
    case compact, standard, loose

    static let title = "图标间距"
    static let minimum: CGFloat = 2

    var label: String {
        switch self {
        case .compact: return "紧凑"
        case .standard: return "标准"
        case .loose: return "宽松"
        }
    }

    func gap(for size: CGFloat) -> CGFloat {
        let fraction: CGFloat = switch self {
        case .compact: 0.08
        case .standard: 0.12
        case .loose: 0.18
        }
        return max(Self.minimum, size * fraction)
    }
}

/// 仅保存在本机。迁移 v1 严格校验旧外观属性表，不能向其中追加字段。
enum DockShelfMaterial: String, Codable {
    case translucent, solid

    static let key = "dockShelfMaterial"
    static let didChange = Notification.Name("DockEchoShelfMaterialDidChange")
    static let searchKey = "shelf-material"
    static let title = "底板材质"
    static let reducedHint = "系统已开启“降低透明度”，暂用实色底板。"
    static let opacityHint = "半透明时恢复此值。"

    static func load(defaults: UserDefaults) -> Self {
        defaults.string(forKey: key).flatMap(Self.init(rawValue:)) ?? .translucent
    }

    func save(defaults: UserDefaults, notify: Bool = true) {
        if self == .translucent { defaults.removeObject(forKey: Self.key) }
        else { defaults.set(rawValue, forKey: Self.key) }
        if notify { NotificationCenter.default.post(name: Self.didChange, object: defaults) }
    }
}

enum ShelfTintDefaults {
    static let key = "dockShelfTint"
    static let didChange = Notification.Name("DockEchoShelfTintDidChange")
    static let strength = 12
    static let strengths = 0...25
    static let color = DockShelfTint.SRGB(red: 22, green: 147, blue: 146)
    static let title = "底板着色"
    static let colorTitle = "自选颜色"
    static let strengthTitle = "着色强度"
    static let searchKey = "shelf-tint"
    static let colorKey = "tint-color"
    static let strengthKey = "tint-strength"
}

/// 全局边线只保存在本机，独立于 v1 的外观字段和每屏配置。
enum DockShelfBorder: String, CaseIterable, Codable {
    case original, none, thin, prominent

    static let key = "dockShelfBorder"
    static let didChange = Notification.Name("DockEchoShelfBorderDidChange")
    static let searchKey = "shelf-border"
    static let title = "底板边线"
    static let originalWidth: CGFloat = 0.5
    static let originalOpacity: CGFloat = 0.3
    static let thinOpacity: CGFloat = 0.5
    static let prominentOpacity: CGFloat = 0.85

    var label: String {
        switch self {
        case .original: return "原样"
        case .none: return "无边线"
        case .thin: return "细边线"
        case .prominent: return "清晰边线"
        }
    }

    static func load(defaults: UserDefaults) -> Self {
        defaults.string(forKey: key).flatMap(Self.init(rawValue:)) ?? .original
    }

    func save(defaults: UserDefaults, notify: Bool = true) {
        if self == .original { defaults.removeObject(forKey: Self.key) }
        else { defaults.set(rawValue, forKey: Self.key) }
        if notify { NotificationCenter.default.post(name: Self.didChange, object: defaults) }
    }
}

/// 所有副本共用，独立于逐屏底板、六项预设与迁移文件。
enum DockShelfShadow: String, CaseIterable {
    case none, soft

    static let key = "dockShelfShadow"
    static let didChange = Notification.Name("DockEchoShelfShadowDidChange")
    static let searchKey = "shelf-shadow"
    static let title = "底板投影"
    static let opacity: Float = 0.2
    static let blur: CGFloat = 3

    var label: String { self == .soft ? "轻柔" : "无" }

    static func load(defaults: UserDefaults) -> Self {
        defaults.string(forKey: key).flatMap(Self.init(rawValue:)) ?? .none
    }

    func save(defaults: UserDefaults, notify: Bool = true) {
        if self == .none { defaults.removeObject(forKey: Self.key) }
        else { defaults.set(rawValue, forKey: Self.key) }
        if notify { NotificationCenter.default.post(name: Self.didChange, object: defaults) }
    }
}

enum ShelfPreset: String, CaseIterable {
    case original = "原样", paper = "暖纸", mist = "夜雾"

    static let title = "外观预设"
    static let searchKey = "shelf-preset"

    var shelf: DisplayShelf {
        switch self {
        case .original:
            return DisplayShelf(DockStyle())
        case .paper:
            let tint = DockShelfTint(mode: .custom, strength: 8, custom: .init(red: 224, green: 135, blue: 44))
            return DisplayShelf(DockStyle(appearance: DockAppearance(theme: .light), shelfMaterial: .solid,
                                          shelfTint: tint, shelfBorder: .thin))
        case .mist:
            return DisplayShelf(DockStyle(appearance: DockAppearance(theme: .dark, opacity: 0.9)))
        }
    }
}

enum ShelfEditor {
    static let scopeKey = "shelf-scope"
    static let scope = "编辑范围"
    static let global = "全局样式"
    static let display = "本屏样式"
    static let displayPrefix = "display-"
    static let modeKey = "display-shelf"
    static let mode = "本屏底板"
    static let follow = "跟随全局"
    static let custom = "本屏自定"
    static let temporary = "系统只提供了临时编号，暂时跟随全局。"
}

enum DockPreviewSample {
    static let displaySize = CGSize(width: 128, height: 74)
    static let menuHeight: CGFloat = 6
    static let railThickness: CGFloat = 10
    static let railFraction: CGFloat = 0.58
    static let gapScale: CGFloat = 0.5
    static let metrics = DockMetrics(settings: DockSettings(tileSize: 56))
    static let front = app(TrashMenuConstants.finderURL, running: true)
    static let photos = app(URL(fileURLWithPath: "/System/Applications/Photos.app"))
    static let messages = app(URL(fileURLWithPath: "/System/Applications/Messages.app"), running: true)
    static let hidden = app(URL(fileURLWithPath: "/System/Applications/Notes.app"), running: true)
    static let items = [
        front, photos, messages, hidden,
        app(URL(fileURLWithPath: "/System/Applications/Music.app"))
    ]
    static let notifications = "3"
    static let windowCount = WindowCountBadge.image(count: 2, pixels: metrics.base * 2)
    static let backdropOpacity = 0.48

    private static func app(_ url: URL, running: Bool = false) -> DockItem {
        let name = url.deletingPathExtension().lastPathComponent
        return DockItem(id: name, url: url, name: name, isRunning: running, kind: .app)
    }
}

enum DockPaging {
    static let button: CGFloat = 24
    static let label: CGFloat = 36
    static let length = button * 2 + label
    static let digit: CGFloat = 11
    static let more = "更多"
}
