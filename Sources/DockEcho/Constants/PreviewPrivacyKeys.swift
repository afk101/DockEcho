import Foundation

enum PreviewPrivacyKeys {
    // Same [String] contract as AppShortcutConstants.excludedPreviewsKey.
    static let applications = AppShortcutConstants.excludedPreviewsKey
    static let displays = "excludedPreviewDisplayKeys"
    static let paused = "pausePreviewsForPrivacy"
    static let mirrors = "hideMirroredPreviews"
    // The two switches are opt-in, both lists default to empty.
}
