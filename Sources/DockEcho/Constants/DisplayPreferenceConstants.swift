import AppKit

enum WindowCountConstants {
    static let minimumSize = CGSize(width: 60, height: 40)
    static let largestCount = 99
    static let heightFraction: CGFloat = 0.43
    static let fontFraction: CGFloat = 0.68
    static let ringFraction: CGFloat = 0.055
    static let pillWhite: CGFloat = 0.12
}

enum ShelfOverlapConstants {
    static let minimumConfirmation: TimeInterval = 0.25
    static let sampleLifetime: TimeInterval = 2.5
    static let fadeDuration: TimeInterval = 0.14
    static let dockBundleID = "com.apple.dock"
}

enum DisplayPreferenceConstants {
    static let keyPrefix = "displaySettings."
    static let defaultEnabled = true
    static let defaultHideOnOverlap = false
    static let defaultRunningItems = RunningItemMode.mirror
    static let runningMenuTitle = "全部运行应用"
    static let runningMenuIcon = NSSize(width: 16, height: 16)
    static let defaultTheme = DockAppearance.Theme.system
    static let defaultShowsWindowCounts = false
    static let iconSizes: ClosedRange<CGFloat> = 16...128
    static let appearanceKey = "dockAppearance"
    static let opacity: ClosedRange<CGFloat> = 0...1
    static let defaultOpacity: CGFloat = 1
    static let cornerRadii: ClosedRange<CGFloat> = 0...36
    static let tintOpacity: CGFloat = 0.72
    static let controlWidth: CGFloat = 224
    static let displayPickerWidth: CGFloat = 136
    static let percentWidth: CGFloat = 46
    static let didChange = Notification.Name("DockEchoDisplaySettingsDidChange")
}
