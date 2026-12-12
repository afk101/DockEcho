import Foundation

enum MoveUndoDefaults {
    static let enabled = "moveUndoEnabled"
    static let duration = "moveUndoDuration"
    static let enabledByDefault = true
    static let seconds = [5, 10, 20, 30]
    static let defaultSeconds = 10
    static let feedbackTime: TimeInterval = 2
    static let elementTimeout: Float = 0.25

    static func validated(_ seconds: Int) -> Int {
        Self.seconds.contains(seconds) ? seconds : defaultSeconds
    }
}

extension UserDefaults {
    var moveUndoEnabled: Bool {
        object(forKey: MoveUndoDefaults.enabled) as? Bool ?? MoveUndoDefaults.enabledByDefault
    }

    var moveUndoDuration: Int {
        MoveUndoDefaults.validated(integer(forKey: MoveUndoDefaults.duration))
    }
}

enum MoveNoticeLayout {
    static let menuTitle = "撤销上次跨屏移动"
    static let menuKey = "z"
    static let edge: CGFloat = 18
    static let horizontal: CGFloat = 16
    static let vertical: CGFloat = 12
    static let gap: CGFloat = 12
    static let labelGap: CGFloat = 3
    static let icon: CGFloat = 24
    static let actionWidth: CGFloat = 64
}
