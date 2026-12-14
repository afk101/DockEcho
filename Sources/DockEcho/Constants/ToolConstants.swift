import AppKit

enum ToolPreferences {
    static let enabledKey = "toolsEnabled"
    static let clockKey = "toolsClock"
    static let secondsKey = "toolsClockSeconds"
    static let weatherKey = "toolsWeather"
    static let musicKey = "toolsMusic"
    static let audioOutputKey = "toolsAudioOutput"
    static let launcherKey = "toolsLauncher"
    static let applicationsKey = "toolsPinnedApplications"
    static let shortcutDestinationKey = "toolsShortcutDestination"
    static let showsLauncher = false
    static let emptyApplications = Data()
    static let showsMusic = false
    static let showsAudioOutput = false
    static let showsWeather = false
    static let enabled = false
    static let showsClock = true
    static let showsSeconds = false
}

extension UserDefaults {
    var toolsAvailable: Bool { !presentationProtected && bool(forKey: ToolPreferences.enabledKey) }

    var toolShortcutDestination: ToolDestination {
        string(forKey: ToolPreferences.shortcutDestinationKey).flatMap(ToolDestination.init(rawValue:)) ?? .top
    }
}

enum ToolDestination: String, CaseIterable {
    case top, audioOutput, launcher

    var title: String {
        switch self {
        case .top: return "顶部"
        case .audioOutput: return "声音输出"
        case .launcher: return "应用启动器"
        }
    }

    var focusHelp: String {
        switch self {
        case .top, .audioOutput: return "按 Tab 移到控件，按 Esc 关闭。"
        case .launcher: return "按 ⌘1 至 ⌘9 打开对应的固定应用，按 Esc 关闭。"
        }
    }
}

enum ToolShortcutSettings {
    static let shortcutKey = "tools-shortcut"
    static let destinationKey = "tools-shortcut-destination"
    static let shortcutAliases = "录制 小工具快捷键 指针所在屏 鼠标屏 open tools widgets hotkey"
    static let destinationAliases = "小工具定位 顶部 声音输出 音频设备 应用启动器 tools audio output launcher"
    static let destinationTitle = "打开时定位"
    static let destinationLabel = "小工具快捷键打开时定位"
    static let help = "在按键时指针所在的屏幕打开小工具。"
    static let pausedHelp = "请先在“小工具”中启用。演示保护期间暂停，保留原设置。"
    static let destinationHelp = "只影响此快捷键。所选组件未开启时，回到顶部并提示。"
}

enum ToolLayout {
    static let title = "小工具"
    static let menuTitle = "小工具…"
    static let panelWidth: CGFloat = 410
    static let initialHeight: CGFloat = 112
    static let margin: CGFloat = 16
    static let gap: CGFloat = 12
    static let radius: CGFloat = 14
    static let focusStroke: CGFloat = 2
    static let clockSize: CGFloat = 36
    static let clockScale: CGFloat = 0.62
    static let tintOpacity = 0.09
}

enum WeatherConstants {
    static let search = "https://geocoding-api.open-meteo.com/v1/search"
    static let forecast = "https://api.open-meteo.com/v1/forecast"
    static let resultLimit = 8
    static let timeout: TimeInterval = 12
}

enum AudioOutputConstants {
    static let confirmationNanoseconds: UInt64 = 1_500_000_000
}

enum MusicConstants {
    static let identifier = "com.apple.Music"
    static let path = "/System/Applications/Music.app"
    static let eventClass: AEEventClass = 0x686F6F6B // hook
    static let timeout: TimeInterval = 8
    static let controlHeight: CGFloat = 24
    static let notRunning = "请先打开系统“音乐”，再试一次。"
    static let permission = "请在系统设置的“隐私与安全性”或“安全性与隐私”中找到“自动化”，允许 DockEcho 控制“音乐”，然后重试。"
}

enum MusicCommand: AEEventID, CaseIterable {
    case previous = 0x50726576 // Prev
    case play = 0x506C6179     // Play
    case pause = 0x50617573    // Paus
    case next = 0x4E657874     // Next
}

enum LauncherConstants {
    static let limit = 9
    static let unavailable = "应用已失效。请在设置中移除后重新添加。"
}
