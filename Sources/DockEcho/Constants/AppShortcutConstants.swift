import Foundation

enum AppShortcutConstants {
    static let enabledKey = "appShortcutsEnabled"
    static let profilesKey = "appShortcutBrowserProfilesEnabled"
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

enum BrowserProfileLayout {
    static let components = [AppShortcutConstants.chrome: ["Google", "Chrome"],
                             AppShortcutConstants.edge: ["Microsoft Edge"]]
    static let directoryPattern = #"\A(Default|Profile [1-9][0-9]*)\z"#
    static let directoryPolicy = "UserDataDir"
    static let stateFile = "Local State"
    static let maxStateBytes = 4 * 1024 * 1024
    static let maxProfiles = 64
}
