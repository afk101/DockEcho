import AppKit

enum FileTrayConstants {
    static let unconfirmedTarget = "无法确认接收文件的是所选应用。请核对安装路径，未尝试其他应用。"
    static let enabledKey = "fileTrayEnabled"
    static let enabledDefault = false
    static let shiftKey = "fileTrayShiftEnabled"
    static let shiftDefault = false
    static let shiftTitle = "按住 Shift 唤出暂存落点"
    static let shiftDetail = "开启文件暂存后，拖动本机文件时按住 Shift，拖进指针旁的落点再松手。需已有辅助功能权限和可用的全局事件。关闭后停止观察拖动。"
    static let clipboardKey = "fileTrayClipboardEnabled"
    static let clipboardDefault = false
    static let clipboardTitle = "复制和粘贴文件引用"
    static let clipboardDetail = "在暂存列表按 ⌘V 加入本机文件或文件夹，按 ⌘C 复制所选引用。复制会替换系统剪贴板，之后开启演示保护也无法撤回。"
    static let clipboardHint = "⌘V 粘贴 · ⌘C 复制引用"
    static let clipboardPreviewHint = "⌘V 粘贴 · ⌘C 复制 · 空格预览"
    static let selectBeforeCopy = "请先选择要复制的项目"
    static let unavailableSelection = "所选原件不可用，未复制"
    static let failedCopy = "未能写入剪贴板"
    static let failedPaste = "请只粘贴可读的本机文件或文件夹"
    static let duplicatePaste = "这些项目已在暂存中"
    static let itemsChanged = Notification.Name("DockEchoFileTrayItemsChanged")
    static let openWithDropKey = "openFilesOnDrop"
    static let openWithDropDefault = true
    static let directoryOnlyAppIDs: Set<String> = ["com.apple.terminal", "com.googlecode.iterm2"]
    static let fileOptions: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
    static let dropBorderWidth: CGFloat = 2
    static let dropRadiusFraction: CGFloat = 0.24
    static let title = "文件暂存"
    static let menuTitle = "显示文件暂存"
    static let itemID = "DockEcho.fileTray"
    static let symbol = "tray.and.arrow.down"
    static let iconCanvas: CGFloat = 128
    static let symbolInset: CGFloat = 0.21
    static let initialSize = NSSize(width: 436, height: 340)
    static let minimumSize = NSSize(width: 320, height: 220)
    static let inset: CGFloat = 14
    static let gap: CGFloat = 10
    static let lineGap: CGFloat = 2
    static let rowHeight: CGFloat = 48
    static let iconSize: CGFloat = 28
    static let radius: CGFloat = 10
    static let columnID = NSUserInterfaceItemIdentifier("trayFiles")
    static let exportOperation = NSDragOperation.copy
}

enum ShiftTrayDefaults {
    static let size = NSSize(width: 176, height: 78)
    static let pointerGap: CGFloat = 22
    static let edge: CGFloat = 8
    static let icon: CGFloat = 24
    static let dash: [CGFloat] = [5, 4]
    static let poll: TimeInterval = 0.05
    static let releaseGrace: TimeInterval = 0.6
    static let invitation = "拖到这里暂存"
    static let release = "松手加入暂存"
    static let detail = "只存引用，原件不动"
    static let activeSymbol = "tray.and.arrow.down.fill"
}

enum TrayCopyDefaults {
    static let enabledKey = "fileTrayCopyEnabled"
    static let enabled = false
    static let foldersKey = "fileTrayCopyFolders.v1"
    static let damaged = "无法读取常用目录，已保留原设置。"
    static let title = "多目录复制"
    static let visibleComponents = 3
    static let columnID = NSUserInterfaceItemIdentifier("trayCopy")
    static let headerHeight: CGFloat = 28
    static let rowHeight: CGFloat = 46
    static let statusHeight: CGFloat = 54
    static let iconSize: CGFloat = 18
    static let action = "复制到…"
}
