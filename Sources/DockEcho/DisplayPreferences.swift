import AppKit

/// Unspecified properties continue to follow the system Dock, including subsequent changes.
struct DisplayPreferences: Codable, Equatable {
    var isEnabled = true
    var orientation: DockOrientation?
    var autohide: Bool?
    var tileSize: CGFloat?

    static func load(for display: String, defaults: UserDefaults = .standard) -> DisplayPreferences {
        guard let data = defaults.data(forKey: DisplayPreferenceConstants.keyPrefix + display),
              let preferences = try? PropertyListDecoder().decode(Self.self, from: data) else { return Self() }
        return preferences
    }

    func save(for display: String, defaults: UserDefaults = .standard) {
        let key = DisplayPreferenceConstants.keyPrefix + display
        if self == Self() {
            defaults.removeObject(forKey: key)
        } else if let data = try? PropertyListEncoder().encode(self) {
            defaults.set(data, forKey: key)
        }
        NotificationCenter.default.post(name: DisplayPreferenceConstants.didChange, object: defaults)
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
