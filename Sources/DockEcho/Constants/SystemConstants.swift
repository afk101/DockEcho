import Foundation

enum ReleaseConstants {
    static let releasesURL = URL(string: "https://github.com/afk101/DockEcho/releases")!
    static let latestURL = releasesURL.appendingPathComponent("latest")
    static let timeout: TimeInterval = 12
    static let versionPattern = #"\A[0-9]+\.[0-9]+\.[0-9]+\z"#
    static let fallbackVersion = "1.2.2"
}

enum LoginItemConstants {
    static let legacyURL = URL(string: "x-apple.systempreferences:com.apple.preference.users?LoginItems")!
    static let usersPane = URL(fileURLWithPath: "/System/Library/PreferencePanes/Accounts.prefPane")
}

enum PermissionStatusText {
    static let title = "权限状态"
    static let searchKey = "permission-status"
    static let recheck = "重新检查"
    static let settings = "系统设置…"
    static let coalescingInterval: TimeInterval = 1
    static let probeDeadline: TimeInterval = 1
    static let settingsDelay: TimeInterval = 0.3
}
