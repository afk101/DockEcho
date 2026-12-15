import AppKit

enum DockOrientation: String, Codable {
    case bottom, left, right
}

/// Settings of the real Dock (System Settings > Desktop & Dock), read from com.apple.dock.
struct DockSettings: Equatable {
    var tileSize: CGFloat = 64                 // tilesize
    var iconSpacing = DockIconSpacing.standard // 仅副本使用，不读写系统程序坞
    var magnification = false                  // magnification
    var largeSize: CGFloat = 128               // largesize
    var customMagnification: CGFloat?          // 仅副本使用，保留倍数直到长栏适配结束
    var orientation: DockOrientation = .bottom // orientation
    var alignment = DockAlignment.center       // 只在普通副本上生效
    var edgeDistance = DockEdgeDistance.initial
    var autohide = false                       // autohide
    var autohideDelay: Double = 0.5            // autohide-delay
    var autohideTimeModifier: Double = 1.0     // autohide-time-modifier
    var revealDelay = DockRevealDelay.system   // 仅普通副本使用，不覆盖系统延迟或动画时长
    // nil 表示所有边段只用原出现延迟。
    var seamDwell: DockSeamDwell? = DockSeamDwell.defaultEnabled ? .initial : nil
    var retractDelay = DockRetractDelay.ms150
    var showIndicators = true                  // show-process-indicators
    var showRecents = true                     // show-recents
    var staticOnly = false                     // static-only
    var launchAnimation = true                 // launchanim

    var includesRecentApps: Bool { showRecents && !staticOnly }

    var maxScale: CGFloat {
        guard magnification else { return 1 }
        if let customMagnification {
            return min(customMagnification, DisplayPreferenceConstants.iconSizes.upperBound / tileSize)
        }
        return min(3, max(1, largeSize / tileSize))
    }

    // MARK: Reading the preferences

    private static let appID = "com.apple.dock" as CFString

    private static let keys = [
        "tilesize", "magnification", "largesize", "orientation", "autohide",
        "autohide-delay", "autohide-time-modifier", "show-process-indicators",
        "show-recents", "static-only", "launchanim",
        PinSetDefaults.sourceKey, "persistent-others", "recent-apps"
    ]

    static func value(_ key: String) -> Any? {
        CFPreferencesCopyAppValue(key as CFString, appID)
    }

    /// 新建工具集只取固定区。读不到不能当成空列表，也不能回退到已缓存的副本。
    static func persistentApps() -> [[String: Any]]? {
        guard CFPreferencesAppSynchronize(appID) else { return nil }
        return value(PinSetDefaults.sourceKey) as? [[String: Any]]
    }

    /// Raw snapshot of every relevant key: used to detect changes.
    static func rawSnapshot(includeFiles: Bool = true) -> NSDictionary {
        CFPreferencesAppSynchronize(appID)
        let d = NSMutableDictionary()
        for k in keys where includeFiles || k != "persistent-others" {
            if let v = value(k) { d[k] = v }
        }
        return d
    }

    static func load() -> DockSettings {
        CFPreferencesAppSynchronize(appID)
        var s = DockSettings()

        func num(_ k: String) -> Double? { (value(k) as? NSNumber)?.doubleValue }
        func flag(_ k: String) -> Bool? { (value(k) as? NSNumber)?.boolValue }

        let sizes = DisplayPreferenceConstants.iconSizes
        if let v = num("tilesize") { s.tileSize = min(max(v, sizes.lowerBound), sizes.upperBound) }
        if let v = num("largesize") { s.largeSize = min(max(v, sizes.lowerBound), sizes.upperBound) }
        s.largeSize = max(s.largeSize, s.tileSize)
        s.magnification = flag("magnification") ?? false
        if let o = value("orientation") as? String, let ori = DockOrientation(rawValue: o) {
            s.orientation = ori
        }
        s.autohide = flag("autohide") ?? false
        s.autohideDelay = max(0, num("autohide-delay") ?? 0.5)
        s.autohideTimeModifier = max(0, num("autohide-time-modifier") ?? 1.0)
        s.showIndicators = flag("show-process-indicators") ?? true
        s.showRecents = flag("show-recents") ?? true
        s.staticOnly = flag("static-only") ?? false
        s.launchAnimation = flag("launchanim") ?? true
        return s
    }
}
