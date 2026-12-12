import AppKit

enum FileTrayConstants {
    static let openWithDropKey = "openFilesOnDrop"
    static let openWithDropDefault = true
    static let fileOptions: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
    static let dropBorderWidth: CGFloat = 2
    static let dropRadiusFraction: CGFloat = 0.24
}
