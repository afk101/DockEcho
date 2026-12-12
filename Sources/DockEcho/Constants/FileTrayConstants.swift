import AppKit

enum FileTrayConstants {
    static let enabledKey = "fileTrayEnabled"
    static let enabledDefault = false
    static let itemsChanged = Notification.Name("DockEchoFileTrayItemsChanged")
    static let openWithDropKey = "openFilesOnDrop"
    static let openWithDropDefault = true
    static let directoryOnlyAppIDs: Set<String> = ["com.apple.terminal", "com.googlecode.iterm2"]
    static let fileOptions: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
    static let dropBorderWidth: CGFloat = 2
    static let dropRadiusFraction: CGFloat = 0.24
}
