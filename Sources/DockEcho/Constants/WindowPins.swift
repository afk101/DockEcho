import Foundation

enum WindowPinDefaults {
    static let enabled = "windowPinsEnabled"
    static let onCopies = "windowPinsOnCopies"
    static let enabledByDefault = false
    static let copiesByDefault = true
    static let capacity = 6
    static let checkInterval: TimeInterval = 1
    static let aliasLimit = 40
    static let title = "固定窗口"
    static let menuTitle = title + "…"
    static let itemID = "DockEcho.WindowPins"
    static let symbol = "pin.fill"
}

extension UserDefaults {
    var windowPinsEnabled: Bool {
        object(forKey: WindowPinDefaults.enabled) as? Bool ?? WindowPinDefaults.enabledByDefault
    }

    var windowPinsOnCopies: Bool {
        object(forKey: WindowPinDefaults.onCopies) as? Bool ?? WindowPinDefaults.copiesByDefault
    }
}

enum WindowPinLayout {
    static let width: CGFloat = 420
    static let minimumWidth: CGFloat = 306
    static let header: CGFloat = 46
    static let footer: CGFloat = 46
    static let minimumRows = 2
    static let visibleRows = 4
    static let editorHeight: CGFloat = 190
}
