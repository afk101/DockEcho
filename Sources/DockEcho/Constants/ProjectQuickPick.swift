import Foundation

enum ProjectQuickPickDefaults {
    static let enabled = "projectQuickPickEnabled"
    static let nameOnly = "projectQuickPickNameOnly"
    static let newWindow = "projectQuickPickNewWindow"
    static let newWindowByDefault = true
    static let newWindowAction = "在新窗口打开"
    static let newWindowButton = "\(newWindowAction)  ⌘↩"
    static let newWindowHelp = "按 Command 和回车，请求 VS Code 在新窗口打开所选文件夹。"
    static let newWindowTitle = "显示“\(newWindowAction)”"
    static let newWindowDetail = "仅适用于 VS Code 正式版的本地文件夹。按 ⌘↩ 请求新窗口，回车仍按原方式打开。"
    static let menuTitle = "查找项目…"
    static let ambiguousInstallation = "无法确认 VS Code 安装"
    static let ambiguousInstallationHelp = "运行中的 VS Code 可能来自另一处安装。请核对后再试。"
}

enum ProjectQuickPickLayout {
    static let scopeFraction: CGFloat = 0.32
    static let icon: CGFloat = 18
    static let nameFraction: CGFloat = 0.34
}
