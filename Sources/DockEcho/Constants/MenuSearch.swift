import AppKit
import Carbon.HIToolbox

enum MenuSearchLimits {
    static let depth = 4       // Named components, including the command.
    static let perMenu = 96
    static let nodes = 600
    static let commands = 400
    static let titleBytes = 512
    static let call: Float = 0.12
    static let scan: TimeInterval = 1.8
    static let wait: TimeInterval = 2

    // AX has no portable flag distinguishing a list of documents from ordinary
    // commands. Positively identify *containers*, not a blacklist of translations.
    static let roots: Set<String> = [
        "文件", "档案", "檔案", "编辑", "編輯", "显示", "顯示", "视图", "檢視", "格式", "插入",
        "排列", "工具", "图像", "影像", "图层", "圖層", "表格", "文本", "文字", "选择", "選取",
        "file", "edit", "view", "format", "insert", "arrange", "tools", "image", "layer", "table", "text", "select"
    ]
    static let submenus: Set<String> = [
        "导出", "导出为", "导出到", "匯出", "輸出", "导入", "导入自", "另存为", "转存为", "新建",
        "图像", "影像", "图形", "图层", "文本", "文字", "表格", "格式", "布局", "排列", "对齐",
        "字体", "字型", "大小", "样式", "转换", "变换", "旋转", "缩放", "查找", "寻找", "拼写和语法",
        "export", "export as", "export to", "import", "save as", "new", "image", "graphics",
        "layer", "text", "table", "format", "layout", "arrange", "align", "font", "size", "style",
        "transformations", "transform", "rotate", "zoom", "find", "spelling and grammar"
    ]
    static let keys: [Int: String] = [
        kVK_Return: "↩", kVK_ANSI_KeypadEnter: "⌤", kVK_Tab: "⇥", kVK_Escape: "⎋",
        kVK_Delete: "⌫", kVK_ForwardDelete: "⌦", kVK_LeftArrow: "←", kVK_RightArrow: "→",
        kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_Home: "↖", kVK_End: "↘",
        kVK_PageUp: "⇞", kVK_PageDown: "⇟", kVK_Space: "空格",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12"
    ]
}

enum MenuSearchLayout {
    static let compactWidth: CGFloat = 360
    static let scopeFraction: CGFloat = 0.33
    static let missingShortcut = "未提供"
}

enum MenuSearchDefaults {
    static let enabled = "menuSearchEnabled"
    static let enabledByDefault = false
    static let menuTitle = "搜索菜单命令…"
    static let dockEcho = "com.glazou.DockEcho"
}

extension UserDefaults {
    var menuSearchEnabled: Bool {
        object(forKey: MenuSearchDefaults.enabled) as? Bool ?? MenuSearchDefaults.enabledByDefault
    }
}
