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
