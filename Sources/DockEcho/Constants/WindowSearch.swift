import Foundation

enum WindowSearchDefaults {
    static let enabled = "windowSearchEnabled"
    static let frontOnly = "windowSearchFrontOnly"
    static let enabledByDefault = false
    static let frontOnlyByDefault = false
    static let menuTitle = "搜索窗口…"
    static let elementTimeout: Float = 0.2
}

extension UserDefaults {
    var windowSearchEnabled: Bool {
        object(forKey: WindowSearchDefaults.enabled) as? Bool ?? WindowSearchDefaults.enabledByDefault
    }

    var windowSearchFrontOnly: Bool {
        object(forKey: WindowSearchDefaults.frontOnly) as? Bool ?? WindowSearchDefaults.frontOnlyByDefault
    }
}
