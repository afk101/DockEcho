import Foundation

enum DragWindowDefaults {
    static let enabled = "dragHoverWindows"
    static let enabledByDefault = false
    static let delay = "dragHoverWindowDelay"
    static let defaultDelay: TimeInterval = 0.6
    static let delays: [TimeInterval] = [0.4, defaultDelay, 0.9, 1.2]
    static let slop: CGFloat = 5
    static let handoff: TimeInterval = 0.4
    static let silence: TimeInterval = 0.5
}

extension UserDefaults {
    var dragWindowsEnabled: Bool {
        object(forKey: DragWindowDefaults.enabled) as? Bool ?? DragWindowDefaults.enabledByDefault
    }

    var dragWindowDelay: TimeInterval {
        let seconds = double(forKey: DragWindowDefaults.delay)
        return DragWindowDefaults.delays.contains(seconds) ? seconds : DragWindowDefaults.defaultDelay
    }
}

enum DragWindowLayout {
    static let width: CGFloat = 352
    static let minimumWidth: CGFloat = 264
    static let header: CGFloat = 40
    static let footer: CGFloat = 36
    static let row: CGFloat = 44
    static let maxRows = 8
    static let inset: CGFloat = 8
    static let badge: CGFloat = 28
    static let map = CGSize(width: 40, height: 26)
    static let pageWidth: CGFloat = 48
    static let radius: CGFloat = 8
}
