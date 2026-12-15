import Foundation

enum PreviewPrivacyKeys {
    // Same [String] contract as AppShortcutConstants.excludedPreviewsKey.
    static let applications = AppShortcutConstants.excludedPreviewsKey
    static let titleOnlyApplications = "titleOnlyPreviewBundleIDs"
    static let displays = "excludedPreviewDisplayKeys"
    static let presentation = "presentationProtection"
    static let presentationTitle = "演示保护"
    static let noScreenCapture = "noScreenCapture"
    static let captureTitle = "不采集屏幕画面"
    static let iconsOnlyTitle = "只用图标和标题"
    static let captureSearchKey = "no-screen-capture"
    static let paused = "pausePreviewsForPrivacy"
    static let mirrors = "hideMirroredPreviews"
    // All switches are opt-in, both lists default to empty.
}

enum PreviewAppMode: CaseIterable {
    case standard, titlesOnly, excluded
}

extension UserDefaults {
    var noScreenCapture: Bool { bool(forKey: PreviewPrivacyKeys.noScreenCapture) }
    var presentationProtected: Bool { bool(forKey: PreviewPrivacyKeys.presentation) }
}
