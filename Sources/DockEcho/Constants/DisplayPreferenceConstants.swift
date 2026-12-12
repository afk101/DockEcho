import AppKit

enum DisplayPreferenceConstants {
    static let keyPrefix = "displaySettings."
    static let iconSizes: ClosedRange<CGFloat> = 16...128
    static let appearanceKey = "dockAppearance"
    static let opacity: ClosedRange<CGFloat> = 0...1
    static let defaultOpacity: CGFloat = 1
    static let cornerRadii: ClosedRange<CGFloat> = 0...36
    static let tintOpacity: CGFloat = 0.72
    static let didChange = Notification.Name("DockEchoDisplaySettingsDidChange")
}
