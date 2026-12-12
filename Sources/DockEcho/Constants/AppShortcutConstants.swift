import Foundation

enum AppShortcutConstants {
    static let enabledKey = "appShortcutsEnabled"
    static let enabledDefault = false
    static let profilesKey = "appShortcutBrowserProfilesEnabled"
    static let profilesDefault = false
    static let excludedPreviewsKey = "excludedPreviewBundleIDs"
    static let chatIDs: Set<String> = ["com.tencent.xinWeChat", "com.electron.lark"]
    static let docker = "com.docker.docker"
    static let dashboard = URL(string: "docker-desktop://dashboard/apps")!
    static let cursor = "com.todesktop.230313mzl4w4u92"
    static let cursorName = "Cursor"
    static let chrome = "com.google.Chrome"
    static let edge = "com.microsoft.edgemac"
    static let terminal = "com.apple.Terminal"
    static let iTerm = "com.googlecode.iterm2"

    static let newWindow = "--new-window"
    static let blankPage = "about:blank"
    static let incognito = "--incognito"
    static let inPrivate = "--inprivate"
    static let profileOption = "--profile-directory="
}

enum AppShortcutSettingsText {
    static let title = "应用快捷菜单"
    static let enabled = "显示应用专属操作"
    static let enabledDetail = "右键单击副本中的应用图标，可新建窗口、选择终端文件夹、快速隐藏微信或飞书，或打开 Docker 面板。"
    static let profiles = "显示浏览器个人资料"
    static let profilesDetail = "右键单击 Chrome 或 Edge 时，读取默认位置的本地资料名称和目录。无痕和 InPrivate 窗口仍受浏览器策略限制。"
}

enum BrowserProfileLayout {
    static let components = [AppShortcutConstants.chrome: ["Google", "Chrome"],
                             AppShortcutConstants.edge: ["Microsoft Edge"]]
    static let directoryPattern = #"\A(Default|Profile [1-9][0-9]*)\z"#
    static let directoryPolicy = "UserDataDir"
    static let stateFile = "Local State"
    static let maxStateBytes = 4 * 1024 * 1024
    static let maxProfiles = 64
}
