import AppKit

enum RunningItemMode: String, Codable {
    case mirror, local
}

/// Unspecified properties continue to follow the system Dock, including subsequent changes.
struct DisplayPreferences: Codable, Equatable {
    var isEnabled = DisplayPreferenceConstants.defaultEnabled
    var orientation: DockOrientation?
    var autohide: Bool?
    var tileSize: CGFloat?
    var runningItems = DisplayPreferenceConstants.defaultRunningItems
    var hideOnOverlap = DisplayPreferenceConstants.defaultHideOnOverlap
    var pinSetID: UUID? // nil follows the global choice, including the system Dock.
    var hidesRunningApps = RunningExclusionDefaults.enabled
    var excludedRunningAppIDs = Set<String>()
    var notificationBadge = NotificationBadgeMode.defaultValue

    var hiddenRunningIDs: Set<String> { hidesRunningApps ? excludedRunningAppIDs : [] }

    /// 应用列表只认标识，不允许把找不到标识时回退的路径当成偏好。
    static func canExcludeRunningApp(_ id: String) -> Bool {
        !id.isEmpty && id != TrashMenuConstants.finderID &&
            id.rangeOfCharacter(from: RunningExclusionDefaults.invalidIDCharacters) == nil
    }

    static func load(for display: String, defaults: UserDefaults = .standard) -> DisplayPreferences {
        var value = defaults.displayPreference(forKey: DisplayPreferenceConstants.keyPrefix + display, fallback: Self())
        if let size = value.tileSize, !DisplayPreferenceConstants.iconSizes.contains(size) {
            value.tileSize = nil
        }
        return value
    }

    func save(for display: String, defaults: UserDefaults = .standard) {
        var value = self
        value.excludedRunningAppIDs = excludedRunningAppIDs.filter(Self.canExcludeRunningApp)
        defaults.saveDisplayPreference(value, forKey: DisplayPreferenceConstants.keyPrefix + display, fallback: Self())
    }

    func applying(to system: DockSettings) -> DockSettings {
        var settings = system
        if let orientation { settings.orientation = orientation }
        if let autohide { settings.autohide = autohide }
        if let tileSize, DisplayPreferenceConstants.iconSizes.contains(tileSize) {
            settings.tileSize = tileSize
            settings.largeSize = max(settings.largeSize, tileSize)
        }
        return settings
    }
}

extension DisplayPreferences {
    /// Adding the mode must not discard an earlier position, size or disabled display.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try values.decode(Bool.self, forKey: .isEnabled)
        orientation = try values.decodeIfPresent(DockOrientation.self, forKey: .orientation)
        autohide = try values.decodeIfPresent(Bool.self, forKey: .autohide)
        tileSize = try values.decodeIfPresent(CGFloat.self, forKey: .tileSize)
        runningItems = (try? values.decode(RunningItemMode.self, forKey: .runningItems))
            ?? DisplayPreferenceConstants.defaultRunningItems
        hideOnOverlap = (try? values.decode(Bool.self, forKey: .hideOnOverlap))
            ?? DisplayPreferenceConstants.defaultHideOnOverlap
        pinSetID = try? values.decode(UUID.self, forKey: .pinSetID)
        hidesRunningApps = (try? values.decode(Bool.self, forKey: .hidesRunningApps))
            ?? RunningExclusionDefaults.enabled
        let ids = (try? values.decode(Set<String>.self, forKey: .excludedRunningAppIDs)) ?? []
        excludedRunningAppIDs = ids.filter(Self.canExcludeRunningApp)
        // 旧版没有此字段，沿用数字；读不懂已有的选择时，不能意外暴露通知。
        if values.contains(.notificationBadge) {
            notificationBadge = (try? values.decode(NotificationBadgeMode.self, forKey: .notificationBadge)) ?? .hidden
        }
    }
}

/// Common shelf appearance. A nil radius keeps the original size-dependent rounding.
struct DockAppearance: Codable, Equatable {
    enum Theme: String, Codable {
        case system, light, dark

        var override: NSAppearance? {
            switch self {
            case .system: return nil
            case .light: return NSAppearance(named: .aqua)
            case .dark: return NSAppearance(named: .darkAqua)
            }
        }
    }

    var theme = DisplayPreferenceConstants.defaultTheme
    var opacity = DisplayPreferenceConstants.defaultOpacity
    var cornerRadius: CGFloat?
    var showsWindowCounts = DisplayPreferenceConstants.defaultShowsWindowCounts

    static func load(defaults: UserDefaults = .standard) -> Self {
        var value = defaults.displayPreference(forKey: DisplayPreferenceConstants.appearanceKey, fallback: Self())
        if !DisplayPreferenceConstants.opacity.contains(value.opacity) {
            value.opacity = DisplayPreferenceConstants.defaultOpacity
        }
        if let radius = value.cornerRadius, !DisplayPreferenceConstants.cornerRadii.contains(radius) {
            value.cornerRadius = nil
        }
        return value
    }

    func save(defaults: UserDefaults = .standard) {
        defaults.saveDisplayPreference(self, forKey: DisplayPreferenceConstants.appearanceKey, fallback: Self())
    }
}

/// Accessibility overrides are applied at display time, never written to preferences.
struct DockStyle: Equatable {
    var appearance = DockAppearance()
    var shelfMaterial = DockShelfMaterial.translucent
    var reduceMotion = false
    var reduceTransparency = false

    var usesSolidShelf: Bool { reduceTransparency || shelfMaterial == .solid }

    // The original HUD material is dark. Tinted and opaque shelves follow their appearance.
    var indicatorInk: NSColor {
        usesSolidShelf || appearance.theme != .system ? .labelColor : .white
    }

    func applying(to settings: DockSettings) -> DockSettings {
        guard reduceMotion else { return settings }
        var result = settings
        result.magnification = false
        result.launchAnimation = false
        return result
    }
}

private extension UserDefaults {
    func displayPreference<Value: Decodable>(forKey key: String, fallback: Value) -> Value {
        guard let data = data(forKey: key) else { return fallback }
        return (try? PropertyListDecoder().decode(Value.self, from: data)) ?? fallback
    }

    func saveDisplayPreference<Value: Encodable & Equatable>(_ value: Value, forKey key: String, fallback: Value) {
        if value == fallback {
            removeObject(forKey: key)
        } else if let data = try? PropertyListEncoder().encode(value) {
            set(data, forKey: key)
        } else {
            return
        }
        NotificationCenter.default.post(name: DisplayPreferenceConstants.didChange, object: self)
    }
}
