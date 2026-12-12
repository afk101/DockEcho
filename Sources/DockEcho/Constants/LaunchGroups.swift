import AppKit
import UniformTypeIdentifiers

enum LaunchGroupDefaults {
    static let enabledKey = "launchGroupsEnabled"
    static let enabled = false
    static let catalogKey = "launchGroups.v1"
    static let newGroup = "新启动组"
    static let callbackTimeout: TimeInterval = 30
    static let excludedTypes: [UTType] = [.executable, .script, .application, .aliasFile, .internetLocation]
    static let excludedExtensions: Set<String> = [
        "app", "command", "terminal", "tool", "workflow", "action", "scpt", "scptd", "applescript",
        "sh", "bash", "zsh", "fish", "shortcuts", "shortcut", "url", "webloc", "fileloc"
    ]
}

enum LaunchIssue: String, LocalizedError {
    case resource = "资源已移动、被替换或不可读。请检查原路径。"
    case application = "应用已变化或不可用。请重新选择。"
    case unsupported = "请选择本机项目、普通文件或目录，不支持脚本、链接和可执行文件。"
    case failed = "打开失败或接收应用不符。请核对路径。"
    case timeout = "未收到确认。请先检查是否已打开。"
    case duplicate = "这项资源已在组内。"

    var errorDescription: String? { rawValue }
}
