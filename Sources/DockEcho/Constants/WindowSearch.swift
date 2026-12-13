import Foundation

enum WindowSearchDefaults {
    static let enabled = "windowSearchEnabled"
    static let frontOnly = "windowSearchFrontOnly"
    static let enabledByDefault = false
    static let frontOnlyByDefault = false
    static let menuTitle = "搜索窗口…"
    static let localFilterKey = "1"
    static let minimizedFilterKey = "2"
    static let elementTimeout: Float = 0.2
    static let concurrentReads = 6
}

extension UserDefaults {
    var windowSearchEnabled: Bool {
        object(forKey: WindowSearchDefaults.enabled) as? Bool ?? WindowSearchDefaults.enabledByDefault
    }

    var windowSearchFrontOnly: Bool {
        object(forKey: WindowSearchDefaults.frontOnly) as? Bool ?? WindowSearchDefaults.frontOnlyByDefault
    }
}

enum WindowSearchLayout {
    static let minimum = CGSize(width: 288, height: 162)
    static let width: CGFloat = 572
    static let compactWidth: CGFloat = 500
    static let header: CGFloat = 58
    static let footer: CGFloat = 36
    static let inset: CGFloat = 8
    static let row: CGFloat = 54
    static let rows: CGFloat = 6
    static let headingSize: CGFloat = 19
    static let icon: CGFloat = 32
    static let labelGap: CGFloat = 2
    static let cornerRadius: CGFloat = 8
    static let horizontalInset: CGFloat = 16
    static let highlightOpacity: CGFloat = 0.20
}
