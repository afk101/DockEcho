import Foundation

enum PreviewPrivacyKeys {
    // Same [String] contract as AppShortcutConstants.excludedPreviewsKey.
    static let applications = AppShortcutConstants.excludedPreviewsKey
    static let displays = "excludedPreviewDisplayKeys"
    static let presentation = "presentationProtection"
    static let presentationTitle = "演示保护"
    static let paused = "pausePreviewsForPrivacy"
    static let mirrors = "hideMirroredPreviews"
    // All switches are opt-in, both lists default to empty.
}

extension UserDefaults {
    var presentationProtected: Bool { bool(forKey: PreviewPrivacyKeys.presentation) }
}
