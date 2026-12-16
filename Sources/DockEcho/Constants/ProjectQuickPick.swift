import Foundation

enum ProjectQuickPickDefaults {
    static let enabled = "projectQuickPickEnabled"
    static let nameOnly = "projectQuickPickNameOnly"
    static let menuTitle = "查找项目…"
    static let ambiguousInstallation = "无法确认 VS Code 安装"
    static let ambiguousInstallationHelp = "运行中的 VS Code 可能来自另一处安装。请核对后再试。"
}

enum ProjectQuickPickLayout {
    static let scopeFraction: CGFloat = 0.32
    static let icon: CGFloat = 18
    static let nameFraction: CGFloat = 0.34
}
