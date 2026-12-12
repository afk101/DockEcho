import AppKit

enum DisplayPreferenceConstants {
    static let keyPrefix = "displaySettings."
    static let iconSizes: ClosedRange<CGFloat> = 16...128
    static let didChange = Notification.Name("DockEchoDisplaySettingsDidChange")
}
