import Foundation

enum OffscreenDefaults {
    static let enabled = "offscreenRecoveryEnabled"
    static let keepSize = "offscreenRecoveryKeepSize"
    static let enabledByDefault = false
    static let keepSizeByDefault = false
    static let menuTitle = "找回屏外窗口…"
    static let scanTimeout: TimeInterval = 3
}

extension UserDefaults {
    var offscreenEnabled: Bool {
        object(forKey: OffscreenDefaults.enabled) as? Bool ?? OffscreenDefaults.enabledByDefault
    }

    var offscreenKeepSize: Bool {
        object(forKey: OffscreenDefaults.keepSize) as? Bool ?? OffscreenDefaults.keepSizeByDefault
    }
}
