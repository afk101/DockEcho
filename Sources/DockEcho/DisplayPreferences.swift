import AppKit

enum RunningItemMode: String, Codable {
    case mirror, local, hidden
}

/// Unspecified properties continue to follow the system Dock, including subsequent changes.
struct DisplayPreferences: Codable, Equatable {
    var isEnabled = DisplayPreferenceConstants.defaultEnabled
    var orientation: DockOrientation?
    var alignment = DockAlignment.center
    var edgeDistance = DockEdgeDistance.initial
    var autohide: Bool?
    var revealDelay = DockRevealDelay.system
    var protectSeams = DockSeamDwell.defaultEnabled
    var seamDwell = DockSeamDwell.initial
    var retractDelay = DockRetractDelay.ms150
    var tileSize: CGFloat?
    var iconSpacing = DockIconSpacing.standard
    var hoverMagnification = DockMagnification.system
    var magnificationPercent = DockMagnification.defaultPercent
    var runningItems = DisplayPreferenceConstants.defaultRunningItems
    var recentApps = RecentAppMode.system
    var hideOnOverlap = DisplayPreferenceConstants.defaultHideOnOverlap
    var hideInFullScreen = DisplayPreferenceConstants.defaultHideInFullScreen
    var pinSetID: UUID? // nil follows the global choice, including the system Dock.
    var hidesRunningApps = RunningExclusionDefaults.enabled
    var excludedRunningAppIDs = Set<String>()
    var notificationBadge = NotificationBadgeMode.defaultValue
    var includeSystemDots = NotificationBadgeMode.defaultIncludeSystemDots
    var shelf: DisplayShelf?

    var magnificationFactor: CGFloat { CGFloat(magnificationPercent) / 100 }

    func resolvedStyle(_ global: DockStyle) -> DockStyle {
        guard let shelf, shelf.isCustom else { return global }
        return shelf.applying(to: global)
    }

    var hiddenRunningIDs: Set<String> { hidesRunningApps ? excludedRunningAppIDs : [] }

    /// 应用列表只认标识，不允许把找不到标识时回退的路径当成偏好。
    static func canExcludeRunningApp(_ id: String) -> Bool {
        !id.isEmpty && id != TrashMenuConstants.finderID &&
            id.rangeOfCharacter(from: RunningExclusionDefaults.invalidIDCharacters) == nil
    }

    static func load(for display: String, defaults: UserDefaults = .standard) -> DisplayPreferences {
        var value = defaults.displayPreference(forKey: DisplayPreferenceConstants.keyPrefix + display, fallback: Self())
        // 数字 ID 会被复用，不能用来记忆或恢复本屏样式。
        if UUID(uuidString: display) == nil { value.shelf = nil; value.hideInFullScreen = false }
        if let size = value.tileSize, !DisplayPreferenceConstants.iconSizes.contains(size) {
            value.tileSize = nil
        }
        return value
    }

    func save(for display: String, defaults: UserDefaults = .standard) {
        var value = self
        if UUID(uuidString: display) == nil { value.shelf = nil; value.hideInFullScreen = false }
        value.excludedRunningAppIDs = excludedRunningAppIDs.filter(Self.canExcludeRunningApp)
        defaults.saveDisplayPreference(value, forKey: DisplayPreferenceConstants.keyPrefix + display, fallback: Self())
    }

    /// 预设不重编码整份逐屏偏好，否则可能把其他选项的读取回退值写回，或丢掉新版字段。
    static func replaceShelf(_ previous: DisplayShelf, with next: DisplayShelf, for display: String,
                             defaults: UserDefaults) -> Bool {
        let key = DisplayPreferenceConstants.keyPrefix + display
        guard UUID(uuidString: display) != nil, previous.isCustom, next.isCustom,
              let data = defaults.data(forKey: key),
              (try? PropertyListDecoder().decode(Self.self, from: data))?.shelf == previous,
              var record = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let encoded = try? PropertyListEncoder().encode(next),
              let shelf = try? PropertyListSerialization.propertyList(from: encoded, format: nil) else { return false }
        record[CodingKeys.shelf.stringValue] = shelf
        guard let updated = try? PropertyListSerialization.data(fromPropertyList: record, format: .binary, options: 0)
        else { return false }
        defaults.set(updated, forKey: key)
        NotificationCenter.default.post(name: DisplayPreferenceConstants.didChange, object: defaults)
        return true
    }

    func applying(to system: DockSettings) -> DockSettings {
        var settings = system
        settings.alignment = alignment
        settings.edgeDistance = edgeDistance
        settings.iconSpacing = iconSpacing
        if hoverMagnification != .system { settings.magnification = hoverMagnification == .custom }
        settings.customMagnification = hoverMagnification == .custom ? magnificationFactor : nil
        if let orientation { settings.orientation = orientation }
        if let autohide { settings.autohide = autohide }
        settings.revealDelay = revealDelay
        settings.seamDwell = protectSeams ? seamDwell : nil
        settings.retractDelay = retractDelay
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
        // 旧配置缺少开关时沿用默认值；已有开关读不出来时，避免意外显示副本。
        if values.contains(.isEnabled) {
            isEnabled = (try? values.decode(Bool.self, forKey: .isEnabled)) ?? false
        }
        shelf = try? values.decode(DisplayShelf.self, forKey: .shelf)
        orientation = try? values.decode(DockOrientation.self, forKey: .orientation)
        alignment = (try? values.decode(DockAlignment.self, forKey: .alignment)) ?? .center
        if let distance = try? values.decode(Int.self, forKey: .edgeDistance), DockEdgeDistance.points.contains(distance) {
            edgeDistance = distance
        }
        autohide = try? values.decode(Bool.self, forKey: .autohide)
        revealDelay = (try? values.decode(DockRevealDelay.self, forKey: .revealDelay)) ?? .system
        protectSeams = (try? values.decode(Bool.self, forKey: .protectSeams)) ?? DockSeamDwell.defaultEnabled
        seamDwell = (try? values.decode(DockSeamDwell.self, forKey: .seamDwell)) ?? .initial
        retractDelay = (try? values.decode(DockRetractDelay.self, forKey: .retractDelay)) ?? .ms150
        tileSize = try? values.decode(CGFloat.self, forKey: .tileSize)
        iconSpacing = (try? values.decode(DockIconSpacing.self, forKey: .iconSpacing)) ?? .standard
        hoverMagnification = (try? values.decode(DockMagnification.self, forKey: .hoverMagnification)) ?? .system
        if let percent = try? values.decode(Int.self, forKey: .magnificationPercent),
           DockMagnification.percents.contains(percent), percent.isMultiple(of: DockMagnification.step) {
            magnificationPercent = percent
        }
        runningItems = (try? values.decode(RunningItemMode.self, forKey: .runningItems))
            ?? DisplayPreferenceConstants.defaultRunningItems
        // 只有缺键的旧档跟随系统；已有选择无法识别时，不在这块屏上展示历史。
        if values.contains(.recentApps) {
            recentApps = (try? values.decode(RecentAppMode.self, forKey: .recentApps)) ?? .hidden
        }
        hideOnOverlap = (try? values.decode(Bool.self, forKey: .hideOnOverlap))
            ?? DisplayPreferenceConstants.defaultHideOnOverlap
        hideInFullScreen = (try? values.decode(Bool.self, forKey: .hideInFullScreen))
            ?? DisplayPreferenceConstants.defaultHideInFullScreen
        pinSetID = try? values.decode(UUID.self, forKey: .pinSetID)
        hidesRunningApps = (try? values.decode(Bool.self, forKey: .hidesRunningApps))
            ?? RunningExclusionDefaults.enabled
        let ids = (try? values.decode(Set<String>.self, forKey: .excludedRunningAppIDs)) ?? []
        excludedRunningAppIDs = ids.filter(Self.canExcludeRunningApp)
        // 旧版没有此字段，沿用数字；读不懂已有的选择时，不能意外暴露通知。
        if values.contains(.notificationBadge) {
            notificationBadge = (try? values.decode(NotificationBadgeMode.self, forKey: .notificationBadge)) ?? .hidden
        }
        includeSystemDots = (try? values.decode(Bool.self, forKey: .includeSystemDots))
            ?? NotificationBadgeMode.defaultIncludeSystemDots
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

/// 本机偏好，不改动 v1 迁移使用的四个 DockAppearance 字段。关闭着色只切换 mode。
struct DockShelfTint: Codable, Equatable {
    enum Mode: String, Codable { case none, accent, custom }

    struct SRGB: Codable, Equatable {
        let red, green, blue: UInt8

        static func from(_ color: NSColor) -> Self? {
            guard let rgb = color.usingColorSpace(.sRGB),
                  let red = UInt8(exactly: (rgb.redComponent * 255).rounded()),
                  let green = UInt8(exactly: (rgb.greenComponent * 255).rounded()),
                  let blue = UInt8(exactly: (rgb.blueComponent * 255).rounded()) else { return nil }
            return Self(red: red, green: green, blue: blue)
        }

        var color: NSColor {
            NSColor(srgbRed: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: 1)
        }
    }

    var mode = Mode.none
    var strength = ShelfTintDefaults.strength
    var custom = ShelfTintDefaults.color

    static func load(defaults: UserDefaults) -> Self {
        defaults.displayPreference(forKey: ShelfTintDefaults.key, fallback: Self()).validated
    }

    fileprivate var validated: Self {
        ShelfTintDefaults.strengths.contains(strength) ? self : Self()
    }

    func save(defaults: UserDefaults, notify: Bool = true) {
        defaults.saveDisplayPreference(self, forKey: ShelfTintDefaults.key, fallback: Self(),
                                       notification: notify ? ShelfTintDefaults.didChange : nil)
    }
}

/// 首次自定才保存快照。跟随期间仍保留六项用户选择，不保存计数或系统辅助功能覆盖。
struct DisplayShelf: Codable, Equatable {
    var isCustom: Bool
    let theme: DockAppearance.Theme
    let opacity: CGFloat
    let cornerRadius: CGFloat?
    let material: DockShelfMaterial
    let tint: DockShelfTint
    let border: DockShelfBorder

    init(_ style: DockStyle) {
        isCustom = true
        theme = style.appearance.theme
        opacity = style.appearance.opacity
        cornerRadius = style.appearance.cornerRadius
        material = style.shelfMaterial
        tint = style.shelfTint
        border = style.shelfBorder
    }

    /// 预览和副本只替换同样的六项，不带入计数或辅助功能状态。
    func applying(to base: DockStyle) -> DockStyle {
        var style = base
        style.appearance.theme = theme
        style.appearance.opacity = opacity
        style.appearance.cornerRadius = cornerRadius
        style.shelfMaterial = material
        style.shelfTint = tint
        style.shelfBorder = border
        return style
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        // 没有可识别的快照时，下一次自定仍应复制全局，而不是使用出厂值。
        guard !values.allKeys.isEmpty else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "空的底板样式"))
        }
        isCustom = (try? values.decode(Bool.self, forKey: .isCustom)) ?? false
        theme = (try? values.decode(DockAppearance.Theme.self, forKey: .theme)) ?? DisplayPreferenceConstants.defaultTheme
        let alpha = try? values.decode(CGFloat.self, forKey: .opacity)
        opacity = alpha.flatMap { DisplayPreferenceConstants.opacity.contains($0) ? $0 : nil }
            ?? DisplayPreferenceConstants.defaultOpacity
        let radius = try? values.decode(CGFloat.self, forKey: .cornerRadius)
        cornerRadius = radius.flatMap { DisplayPreferenceConstants.cornerRadii.contains($0) ? $0 : nil }
        material = (try? values.decode(DockShelfMaterial.self, forKey: .material)) ?? .translucent
        tint = (try? values.decode(DockShelfTint.self, forKey: .tint))?.validated ?? DockShelfTint()
        border = (try? values.decode(DockShelfBorder.self, forKey: .border)) ?? .original
    }
}

/// Accessibility overrides are applied at display time, never written to preferences.
struct DockStyle: Equatable {
    var appearance = DockAppearance()
    var shelfMaterial = DockShelfMaterial.translucent
    var shelfTint = DockShelfTint()
    var shelfBorder = DockShelfBorder.original
    var shelfShadow = DockShelfShadow.none
    var reduceMotion = false
    var reduceTransparency = false
    var increaseContrast = false

    static func load(defaults: UserDefaults) -> Self {
        Self(appearance: DockAppearance.load(defaults: defaults), shelfMaterial: DockShelfMaterial.load(defaults: defaults),
             shelfTint: DockShelfTint.load(defaults: defaults), shelfBorder: DockShelfBorder.load(defaults: defaults),
             shelfShadow: DockShelfShadow.load(defaults: defaults))
    }

    /// 沿用各自的存储格式。最后一次通知才让副本读取整套样式，不显示过渡组合。
    func saveChanges(from old: Self, defaults: UserDefaults) {
        let appearanceChanged = appearance != old.appearance
        let tintChanged = shelfTint != old.shelfTint
        let borderChanged = shelfBorder != old.shelfBorder
        let materialChanged = shelfMaterial != old.shelfMaterial
        if shelfShadow != old.shelfShadow {
            let onlyShadow = !appearanceChanged && !materialChanged && !tintChanged && !borderChanged
            shelfShadow.save(defaults: defaults, notify: onlyShadow)
        }
        if materialChanged {
            shelfMaterial.save(defaults: defaults, notify: !appearanceChanged && !tintChanged && !borderChanged)
        }
        if tintChanged { shelfTint.save(defaults: defaults, notify: !appearanceChanged && !borderChanged) }
        if borderChanged { shelfBorder.save(defaults: defaults, notify: !appearanceChanged) }
        if appearanceChanged { appearance.save(defaults: defaults) }
    }

    var usesSolidShelf: Bool { reduceTransparency || shelfMaterial == .solid }
    var shelfOpacity: CGFloat { usesSolidShelf ? 1 : appearance.opacity }

    var shelfShadowOpacity: Float {
        guard shelfShadow == .soft, !increaseContrast else { return 0 }
        return DockShelfShadow.opacity * Float(shelfOpacity)
    }

    var effectiveShelfBorder: DockShelfBorder {
        guard shelfOpacity > 0 else { return .none }
        return increaseContrast ? .prominent : shelfBorder
    }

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

    func saveDisplayPreference<Value: Encodable & Equatable>(_ value: Value, forKey key: String, fallback: Value,
                                                            notification: Notification.Name? = DisplayPreferenceConstants.didChange) {
        if value == fallback {
            removeObject(forKey: key)
        } else if let data = try? PropertyListEncoder().encode(value) {
            set(data, forKey: key)
        } else {
            return
        }
        if let notification { NotificationCenter.default.post(name: notification, object: self) }
    }
}
