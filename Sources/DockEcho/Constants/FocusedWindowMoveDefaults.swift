import Foundation

enum FocusedWindowMoveDefaults {
    static let target = "focusedWindowMoveTarget"
    static let shrink = "focusedWindowMoveShrink"
    static let shrinkByDefault = false
    static let selectionLifetime: TimeInterval = 1
}

enum FocusedWindowTarget: String {
    case next, pointer
}

extension UserDefaults {
    var focusedWindowTarget: FocusedWindowTarget {
        string(forKey: FocusedWindowMoveDefaults.target).flatMap(FocusedWindowTarget.init(rawValue:)) ?? .next
    }

    var focusedWindowShrink: Bool {
        object(forKey: FocusedWindowMoveDefaults.shrink) as? Bool ?? FocusedWindowMoveDefaults.shrinkByDefault
    }
}
