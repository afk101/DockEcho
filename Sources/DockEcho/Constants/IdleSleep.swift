import Foundation

enum IdleSleepDefaults {
    static let enabled = "idleSleepMenuEnabled"
    static let duration = "idleSleepMinutes"
    static let enabledByDefault = false
    static let minutes = [15, 30, 60, 120]
    static let defaultMinutes = 30
    static let secondsPerMinute: TimeInterval = 60
    static let title = "临时保持唤醒"
    static let assertionName = "DockEcho: Temporary Keep Awake"

    static func validated(_ value: Int) -> Int {
        minutes.contains(value) ? value : defaultMinutes
    }
}

extension UserDefaults {
    var idleSleepMenuEnabled: Bool {
        object(forKey: IdleSleepDefaults.enabled) as? Bool ?? IdleSleepDefaults.enabledByDefault
    }

    var idleSleepMinutes: Int {
        IdleSleepDefaults.validated(integer(forKey: IdleSleepDefaults.duration))
    }
}
