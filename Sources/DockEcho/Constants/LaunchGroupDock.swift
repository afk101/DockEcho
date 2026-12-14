import Foundation

enum LaunchGroupDock {
    static let enabledKey = "launchGroupDockEntry"
    static let targetKey = "launchGroupDockTarget"
    static let itemID = "DockEcho.LaunchGroups"
    static let symbol = "square.grid.2x2.fill"
    static let change = "在面板中换组…"
    static let rowID = "dockecho.settings.launch-group-dock-entry"
    static let title = "在副本显示启动组入口"
    static let follow = "上次所选"
    static let missing = "请重新选择"
    static let reminder = "指定的启动组已不存在，请在「最近项目」重新选择。"
}

extension UserDefaults {
    var launchGroupDockAvailable: Bool {
        launchGroupsAvailable && object(forKey: LaunchGroupDock.enabledKey) as? Bool == true
    }
}
