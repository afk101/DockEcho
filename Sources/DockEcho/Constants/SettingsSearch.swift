import Foundation

/// Only product text belongs here. Never build the index from rendered rows, user defaults or AX.
struct SettingsSearchItem: Identifiable {
    let key: String
    let category: SettingsCategory?
    let section: String
    let title: String
    let aliases: String
    let parent: String?

    var id: String { SettingsSearchStyle.prefix + key }
    var path: String { [category?.rawValue, section].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " › ") }
    var label: String { title + "，" + path }
    var needsAutohide: Bool { parent == "autohide" || parent == DockSeamDwell.protectionKey }

    // Some static settings titles are themselves app names. Use their fixed source order instead.
    var announcementTitle: String {
        if key == "login" { return "登录时启动" }
        if let index = ProjectMenuPreference.recentOptions.firstIndex(where: { key == "recent-" + $0.id }) {
            return "最近项目来源 \(index + 1)"
        }
        return title
    }
}

enum SettingsSearchIndex {
    static let items: [SettingsSearchItem] = {
        var rows: [SettingsSearchItem] = []
        func add(_ key: String, _ page: SettingsCategory?, _ section: String, _ title: String,
                 _ aliases: String = "", after parent: String? = nil) {
            rows.append(.init(key: key, category: page, section: section, title: title, aliases: aliases, parent: parent))
        }

        add("search", nil, "设置侧栏", "搜索设置", "设置搜索 查找设置 ⌘F Command F 全部 本页")
        let screens = SettingsWindowText.displaysGroup
        add("primary", .general, screens, GeneralPreference.includePrimaryScreen.title, "主屏 同屏副本 Dock")
        add("open-here", .general, screens, GeneralPreference.openOnClickedDisplay.title, "移到本屏 跟随鼠标")
        add("fit", .general, screens, GeneralPreference.keepWindowsClearOfDock.title, "自动留边 避让 遮挡")
        add("fit-exceptions", .general, screens, "例外应用", "自动留边例外 排除应用 添加应用", after: "fit")
        add("general-previews", .general, SettingsWindowText.windowsGroup, GeneralPreference.showWindowPreviews.title)
        add("undo", .general, "跨屏移动", "允许撤销跨屏移动", "移窗撤销 ⌥⌘Z")
        add("undo-limit", .general, "跨屏移动", "撤销时限", "秒 时间", after: "undo")
        add("offscreen", .general, "屏外窗口", "启用找回屏外窗口", "移回 丢失 显示器 断开")
        add("keep-size", .general, "屏外窗口", "只找回能保留原大小的窗口", "不缩小", after: "offscreen")
        add(PermissionStatusText.searchKey, .general, "", PermissionStatusText.title,
            "辅助功能 屏幕录制 录屏 重新检查 Accessibility Screen Recording")
        add("export", .general, "迁移通用设置", "保存到本机", "导出设置 JSON 备份")
        add("import", .general, "迁移通用设置", "从文件导入", "导入预览 JSON 恢复")

        add("limit", .projects, SettingsWindowText.projectsGroup, SettingsWindowText.field, "数量 上限 历史")
        add("custom-limit", .projects, SettingsWindowText.projectsGroup, SettingsWindowText.custom, "最近项 上限")
        for option in ProjectMenuPreference.recentOptions {
            add("recent-" + option.id, .projects, ProjectMenuSettingsText.recent, option.title,
                option.id == TrashMenuConstants.finderID ? "Finder 文件夹" : "工作区")
        }
        add("pin-projects", .projects, ProjectMenuSettingsText.pins, ProjectMenuSettingsText.pinTitle, "收藏")
        add("quick-pick", .projects, "项目查找", "在副本右键菜单中显示“\(ProjectQuickPickDefaults.menuTitle)”", "搜索项目 项目搜索")
        add("quick-scope", .projects, "项目查找", "匹配范围", "名称 路径 查找项目", after: "quick-pick")
        add("quick-new-window", .projects, "项目查找", ProjectQuickPickDefaults.newWindowTitle,
            "VS Code VSCode 正式版 本地文件夹 新窗 ⌘↩ ⌘回车 Command Return", after: "quick-pick")
        let groups = LaunchGroupDefaults.title
        add("launch-groups", .projects, groups, "启用项目启动组", "批量打开")
        add("new-group", .projects, groups, "新建组", "创建启动组", after: "launch-groups")
        add("current-group", .projects, groups, "当前启动组", "切换启动组", after: "new-group")
        add("group-name", .projects, groups, "组名", "重命名启动组", after: "new-group")
        add("delete-group", .projects, groups, "删除组…", "移除启动组", after: "new-group")
        add("group-resources", .projects, groups, "添加资源", "勾选随组打开的资源 更换应用", after: "new-group")
        add("launch-group-dock-entry", .projects, groups, "在副本显示启动组入口", "启动组图标 Dock 程序坞图标 Launch Group", after: "launch-groups")
        add("launch-group-choice", .projects, groups, "点击时显示", "指定组 上次所选", after: "launch-group-dock-entry")

        let apps = AppShortcutSettingsText.title
        add("app-actions", .applications, apps, AppShortcutSettingsText.enabled, "右键 新建窗口 终端 微信 飞书 Docker")
        add("profiles", .applications, apps, AppShortcutSettingsText.profiles, "Chrome Edge 无痕", after: "app-actions")
        add("menu-search", .applications, "菜单命令", "启用菜单搜索", "查找菜单 搜索菜单命令 快捷键")

        add("previews", .previews, "", GeneralPreference.showWindowPreviews.title, "悬停")
        add("preview-delay", .previews, "", "显示延迟", "等待时间 悬停 秒", after: "previews")
        add("skip-single", .previews, "", "只有一个窗口时跳过", "单窗口", after: "previews")
        add("preview-scope", .previews, "显示方式", PreviewDefaults.scopeTitle, "仅本屏 全部屏幕 预览范围 屏幕范围 悬停", after: "previews")
        add("layout", .previews, "显示方式", "布局", "自动 缩略图 标题列表", after: "previews")
        add("thumbnail-size", .previews, "显示方式", "缩略图大小", "尺寸", after: "layout")
        add("sort", .previews, "显示方式", "组内排序", "标题 顺序", after: "previews")
        add("minimized-last", .previews, "显示方式", PreviewDefaults.minimizedLastTitle,
            "组内排序 最小化置后 排到最后 悬停", after: "previews")
        add("magnify", .previews, "显示方式", "悬停放大", "大图", after: "previews")
        add("zoom-refresh", .previews, "显示方式", PreviewDefaults.refreshZoomTitle,
            "动态预览 窗口进度 大图", after: "magnify")
        add("zoom-rate", .previews, "显示方式", PreviewDefaults.zoomRateTitle,
            "每秒一次 每秒两次 1 次/秒 2 次/秒", after: "zoom-refresh")
        add("minimize", .previews, "显示方式", PreviewDefaults.minimizeTitle, "最小化按钮 恢复", after: "previews")
        add("minimize-style", .previews, "显示方式", "按钮显示方式", "最小化 还原 常显 悬停显示", after: "minimize")
        add("cross-display-actions", .previews, PreviewDefaults.crossDisplaySection,
            PreviewDefaults.crossDisplayActionsTitle, "悬停 跨屏按钮", after: "previews")
        add("original", .previews, PreviewDefaults.crossDisplaySection, PreviewDefaults.clickTitle,
            "优先在原屏激活 单击窗口 在原屏切换 移到本屏 Option", after: "previews")
        add("pins", .previews, WindowPinDefaults.title, "启用固定窗口", "图钉 别名")
        add("pins-on-copies", .previews, WindowPinDefaults.title, "在副本中显示固定窗口", "图钉", after: "pins")
        add("pair", .previews, "双窗并排", "启用双窗并排", "左右 上下排列 分屏", after: "previews")
        add("pair-side", .previews, "双窗并排", PreviewDefaults.pairSideTitle, "上下并排 上半 下半 上方 下方 左侧 右侧", after: "pair")
        add("pair-ratio", .previews, "双窗并排", PreviewDefaults.pairRatioTitle,
            "并排比例 \(PairRatio.halves.label) \(PairRatio.currentTwoThirds.label) 三分之二 2/3 2:1 2∶1 主窗", after: "pair")

        add("presentation", .privacy, "", PreviewPrivacyKeys.presentationTitle, "共享屏幕 隐藏敏感内容")
        add("pause", .privacy, "预览限制", "暂停所有预览", "文件夹 窗口")
        add(PreviewPrivacyKeys.captureSearchKey, .privacy, "预览限制", PreviewPrivacyKeys.captureTitle,
            "\(PreviewPrivacyKeys.iconsOnlyTitle) 不录屏 不抓图 缩略图 同屏底图")
        add("mirrors", .privacy, "预览限制", "自动停用镜像屏预览", "投屏 镜像保护")
        add("privacy-lists", .privacy, "预览限制", "查看应用和显示器限制", "停用列表")
        add("exclude-app", .privacy, PreviewPrivacyKeys.appSection, PreviewPrivacyKeys.appTitle,
            "\(PreviewAppMode.titlesOnly.title) 仅标题 缩略图 悬停放大 完全排除 排除应用 添加应用 按应用停用 不显示所选应用的窗口",
            after: "privacy-lists")
        add("exclude-screen", .privacy, "预览限制", "按显示器停用", "排除屏幕", after: "privacy-lists")

        let style = "所有副本的外观"
        add("hide", .displays, style, "暂时隐藏所有副本", "恢复显示")
        let display = "显示器"
        add("screen", .displays, display, DisplayPreferenceConstants.displayPickerTitle, "切换屏幕")
        add(CopyStatus.searchKey, .displays, display, CopyStatus.title, "看不到副本 没有副本 副本不显示")
        add("enabled", .displays, display, "在此屏幕显示副本", "本屏")
        add("display-pins", .displays, display, PinSetDefaults.displayTitle, "跟随全局", after: "pin-sets")
        add("running", .displays, display, "运行应用",
            "镜像全部 本屏运行项 \(DisplayPreferenceConstants.hideUnpinnedTitle)运行项 不显示未固定运行项 只留固定应用")
        add(RecentAppMode.searchKey, .displays, display, RecentAppMode.title, "本屏 隐藏最近应用 跟随系统 最近使用的应用 程序坞")
        add(NotificationBadgeMode.searchKey, .displays, display, NotificationBadgeMode.title, NotificationBadgeMode.aliases)
        add(NotificationBadgeMode.systemDotKey, .displays, display, NotificationBadgeMode.systemDotTitle,
            "符号角标 系统程序坞 未读圆点 \(DockBadgeConstants.systemDot)", after: NotificationBadgeMode.searchKey)
        add("running-exclusions", .displays, display, RunningExclusionDefaults.title, "逐屏隐藏运行应用 本屏 排除")
        add("add-running-exclusion", .displays, display, RunningExclusionDefaults.addLabel, "添加应用", after: "running-exclusions")
        add("position", .displays, display, "位置", "左侧 底部 右侧")
        add(DockAlignment.searchKey, .displays, display, DockAlignment.title, "本屏 副本 位置 左 中 右 上 下 居中 布局示意")
        add(DockEdgeDistance.searchKey, .displays, display, DockEdgeDistance.title, "本屏 副本 离边距离 距屏边距离 贴边 间隙")
        add("autohide", .displays, display, "自动隐藏", "跟随系统", after: "overlap")
        add(DockRevealDelay.searchKey, .displays, display, DockRevealDelay.title,
            "本屏 自动隐藏 屏边 停留 唤出延迟 立即 跟随系统 0.3 秒", after: "autohide")
        add(DockSeamDwell.protectionKey, .displays, display, DockSeamDwell.protectionTitle,
            "本屏 自动隐藏 相邻屏 并排 上下 接缝 防误触 防误弹", after: "autohide")
        add(DockSeamDwell.searchKey, .displays, display, DockSeamDwell.title,
            "本屏 自动隐藏 跨屏 等待 毫秒 " + DockSeamDwell.allCases.map(\.label).joined(separator: " "),
            after: DockSeamDwell.protectionKey)
        add(DockRetractDelay.searchKey, .displays, display, DockRetractDelay.title,
            "本屏 自动隐藏 离开 隐藏延迟 0.15 0.4 0.8 秒", after: "autohide")
        add("overlap", .displays, display, "窗口重叠时隐藏", "遮挡 智能隐藏")
        add(DisplayPreferenceConstants.fullScreenKey, .displays, display, DisplayPreferenceConstants.fullScreenTitle,
            "本屏 全屏隐藏 全屏让位 macOS fullscreen")
        add("icon-size", .displays, display, "图标大小", "跟随系统 尺寸 设定 实际 自动缩小 空间不足")
        add("icon-spacing", .displays, display, DockIconSpacing.title, "本屏 紧凑 标准 宽松 间隔")
        add(DockMagnification.searchKey, .displays, display, DockMagnification.title,
            "本屏 图标悬停放大 跟随系统 关闭 自定 模式 减少动态效果")
        add(DockMagnification.factorKey, .displays, display, DockMagnification.factorTitle,
            "本屏 图标 悬停放大倍数 比例", after: DockMagnification.searchKey)
        add("reset-display", .displays, display, "恢复此屏默认设置", "重置")
        add(ShelfEditor.scopeKey, .displays, "底板样式", ShelfEditor.scope, "作用域 编辑样式")
        add(ShelfEditor.modeKey, .displays, ShelfEditor.display, ShelfEditor.mode, "本屏自定 跟随全局 恢复继承 逐屏")
        func shelf(_ key: String, _ title: String, _ aliases: String = "", after parent: String? = nil) {
            let prefix = ShelfEditor.displayPrefix
            add(key, .displays, ShelfEditor.global, title, "全局\(title) \(aliases)", after: parent)
            add(prefix + key, .displays, ShelfEditor.display, "本屏" + title, "逐屏\(title) \(aliases)",
                after: parent.map { prefix + $0 })
        }
        shelf("appearance-preview", "外观预览", "模拟 示例背景")
        shelf(ShelfPreset.searchKey, ShelfPreset.title, "底板预设 原样 暖纸 夜雾 试用 撤销预设")
        shelf("theme", "主题", "浅色 深色 跟随系统")
        shelf(DockShelfMaterial.searchKey, DockShelfMaterial.title, "半透明 实色 磨砂 降低透明度")
        shelf(DockShelfBorder.searchKey, DockShelfBorder.title, "原样 无边线 细边线 清晰边线 边框 描边 提高对比度")
        shelf(ShelfTintDefaults.searchKey, ShelfTintDefaults.title, "系统强调色 底板颜色 色调")
        shelf(ShelfTintDefaults.colorKey, ShelfTintDefaults.colorTitle, "底板着色 色井 选色 自定义颜色",
            after: ShelfTintDefaults.searchKey)
        shelf(ShelfTintDefaults.strengthKey, ShelfTintDefaults.strengthTitle, "底板着色 浓度",
            after: ShelfTintDefaults.searchKey)
        shelf("opacity", "背景不透明度", "透明度", after: DockShelfMaterial.searchKey)
        shelf("radius", "圆角")
        add(DockShelfShadow.searchKey, .displays, style, DockShelfShadow.title, "轻柔 底板阴影 全局投影")
        add("active-mark", .displays, style, ActiveAppMark.title, "前台应用标记 运行点 强调色短线 指示器")
        add("running-mark", .displays, style, RunningAppMark.title, "原样 隐藏时空心 已隐藏应用 运行点 圆环 运行指示器")
        add("hover-name", .displays, style, HoverNameMode.title, "图标名称 鼠标 名称提示 应用名 原样 停留后 关闭")
        add("counts", .displays, style, "显示窗口数量", "角标 计数")
        add("reset-style", .displays, style, "恢复默认外观", "重置全局外观")
        let pins = PinSetDefaults.title
        add("pin-sets", .displays, pins, "启用固定工具集", "固定应用 \(PinOrderStyle.title) 拖动 插入")
        add(PinSetDefaults.repairKey, .displays, pins, PinSetDefaults.repairTitle,
            "修复 失效应用 固定应用 更新 移动 安装路径", after: "pin-apps")
        add("copy-pin", .displays, pins, CopyPinDefaults.title, "副本右键固定应用", after: "pin-sets")
        add("pin-recent", .displays, pins, CopyPinDefaults.recentTitle, "右键固定最近应用", after: "copy-pin")
        let swap = CopyPinSwapDefaults.self
        add(swap.searchKey, .displays, pins, swap.title, swap.aliases, after: "pin-sets")
        add(swap.rangeKey, .displays, pins, swap.rangeTitle, swap.rangeAliases, after: swap.searchKey)
        add("global-pins", .displays, pins, "全局工具集", "跟随系统", after: "pin-sets")
        add("new-pins", .displays, pins, "新建工具集", "创建工具集", after: "pin-sets")
        add("system-pins", .displays, pins, PinSetDefaults.importTitle, "系统程序坞 Dock 复制 导入 固定应用", after: "pin-sets")
        add("pin-name", .displays, pins, "组名", "重命名工具集", after: "global-pins")
        add("delete-pins", .displays, pins, "删除组…", "移除工具集", after: "global-pins")
        add("pin-apps", .displays, pins, "固定应用", "添加应用 排序 上移 下移 移除", after: "global-pins")
        add(PinSetDefaults.separatorKey, .displays, pins, PinSetDefaults.separatorTitle,
            "固定应用 分隔线 分段 分组", after: "pin-apps")

        let drop = "文件拖放"
        add("open-drop", .files, drop, "拖到应用图标打开", "拖拽")
        add("drag-window", .files, drop, "拖动悬停唤窗", "拖拽 激活窗口")
        add("drag-delay", .files, drop, "每次停留", "唤窗 等待时间", after: "drag-window")
        add("tray", .files, drop, "在副本中显示文件暂存", "暂存板")
        add("tray-preview", .files, drop, "空格预览", "暂存预览 快速查看 PDF", after: "tray")
        add("tray-selected", .files, drop, "仅浏览所选", "暂存空格预览 多选", after: "tray-preview")
        add("tray-shift", .files, drop, FileTrayConstants.shiftTitle,
            "⇧ 拖动文件 拖放 手势 指针 访达 Finder", after: "tray")
        add("tray-clipboard", .files, drop, FileTrayConstants.clipboardTitle,
            "暂存列表 剪贴板 剪切板 访达 Finder ⌘C ⌘V Command C V", after: "tray")
        add("copy", .files, TrayCopyDefaults.title, "在暂存中显示“复制到…”", "批量复制")
        add("destinations", .files, TrayCopyDefaults.title, "常用目录", "复制目标 添加目录", after: "copy")
        add("shelf", .files, ShelfFolderDefaults.title, ShelfFolderDefaults.enable, "文件夹 自选目录")
        add("shelf-only", .files, ShelfFolderDefaults.title, ShelfFolderDefaults.only, "系统目录", after: "shelf")
        add("shelf-copy", .files, ShelfFolderDefaults.title, ShelfFolderDefaults.copyTitle,
            "拖放 自选目录 只复制 先确认 同名跳过", after: "shelf")
        add("shelf-add", .files, ShelfFolderDefaults.title, "自选目录", "添加文件夹 排序 移除", after: "shelf")
        add(ShelfFolderDefaults.scopeKey, .files, ShelfFolderDefaults.title, ShelfFolderDefaults.scope,
            "指定固定工具集 本屏工具集 全部副本 文件夹 作用域", after: "shelf-add")
        add("folders", .files, "文件夹", "悬停时浏览文件夹", "文件夹快览 目录")
        add("folder-delay", .files, "文件夹", "显示延迟", "等待时间 悬停 秒", after: "folders")
        add("folder-sort", .files, "文件列表", "排序方式", "文件夹 名称 修改日期 添加日期", after: "folders")
        add("hidden-files", .files, "文件列表", "显示隐藏文件", "文件夹", after: "folders")
        rows.append(FolderFilterSettings.toggle)
        rows.append(FolderFilterSettings.scope)
        rows.append(FolderTrayAction.setting)
        add("folder-preview", .files, "文件列表", "按空格预览文件", "文件夹 快速查看 图片 PDF", after: "folders")
        add("subfolders", .files, "文件列表", "在列表中浏览子文件夹", "逐层浏览 目录", after: "folders")

        for gesture in MouseGesture.allCases {
            let wheel = gesture == .scrollUp || gesture == .scrollDown
            add(gesture.rawValue, .mouse, wheel ? MouseShortcutConstants.wheelTitle : MouseShortcutConstants.title,
                gesture.title, wheel ? "滚动 切换窗口" : "点击")
        }
        add(MouseShortcutConstants.chooseKey, .mouse, MouseShortcutConstants.title, MouseShortcutConstants.chooseTitle,
            "单击 选窗口 多窗口 选择窗口 点击 预览 原屏", after: "previews")

        add("login", .system, "启动", "登录时启动 DockEcho", "登录项 开机 自启动")
        add("updates", .system, "软件更新", "检查更新", "当前版本 GitHub")
        let windows = "窗口搜索"
        add("window-search", .system, windows, "启用窗口搜索", "查找窗口")
        add("window-scope", .system, windows, "搜索范围", "仅前台应用 全部应用", after: "window-search")
        add("window-search-rank", .system, windows, WindowSearchDefaults.rankTitle,
            "相关性 精确 完全匹配 前缀 包含 排序", after: "window-search")
        add("window-search-highlight", .system, windows, WindowSearchDefaults.highlightTitle,
            "高亮 命中 加粗 应用名 窗口标题", after: "window-search")
        add("window-location", .system, windows, WindowSearchDefaults.locationTitle, "位置示意图 仅同名", after: "window-search")
        add("move-here", .system, windows, WindowSearchDefaults.moveTitle, "Option 回车 移到本屏 跨屏移动", after: "window-search")
        add("window-search-minimize", .system, windows, WindowSearchDefaults.minimizeTitle,
            "⌃回车 ⌃↩ Control 回车 收起窗口", after: "window-search")
        add("awake", .system, "睡眠", "在菜单栏显示“\(IdleSleepDefaults.title)”", "防止休眠 保持清醒")
        add("awake-limit", .system, "睡眠", "保持唤醒时长", "定时 分钟", after: "awake")
        let keys = "全局快捷键"
        add("copies-shortcut", .system, keys, ShortcutAction.toggleCopies.title, "录制")
        add(ShortcutConstants.browseKey, .system, keys, ShortcutAction.browseCopy.title,
            "方向键 键盘导航 录制 指针所在屏 打开应用")
        add(ShortcutConstants.chooseKey, .system, keys, ShortcutConstants.chooseTitle,
            "副本图标 键盘选窗 窗口列表 原屏切换")
        add(ShortcutConstants.presentationShortcutKey, .system, keys, ShortcutAction.enablePresentationProtection.title,
            "演示保护快捷键 共享屏幕 录制")
        add("tray-shortcut", .system, keys, ShortcutAction.openFileTray.title, "录制", after: "tray")
        add("search-shortcut", .system, keys, ShortcutAction.openWindowSearch.title, "录制", after: "window-search")
        add("window-pin-shortcut", .system, keys, "固定窗口", "固定窗口快捷键 窗口别名 录制 图钉 pinned windows", after: "pins")
        add(ShortcutConstants.cycleKey, .system, keys, ShortcutAction.cycleSameScreen.title, ShortcutConstants.cycleAliases)
        add(ShortcutConstants.previousKey, .system, keys, ShortcutAction.previousWindow.title,
            ShortcutConstants.previousAliases)
        let move = FocusedWindowMoveDefaults.self
        add(move.shortcutKey, .system, keys, ShortcutAction.moveFocusedWindow.title, move.shortcutAliases)
        add(move.targetKey, .system, keys, move.targetTitle, move.targetAliases)
        add(move.fitKey, .system, keys, move.fitTitle, move.fitAliases)
        for direction in WindowMoveDirection.allCases {
            add(direction.searchKey, .system, keys, direction.action.title, direction.aliases)
        }
        for direction in WindowMoveDirection.allCases {
            add(direction.focusSearchKey, .system, keys, direction.focusTitle, direction.focusAliases)
        }
        let tools = ToolShortcutSettings.self
        add(tools.shortcutKey, .system, keys, ShortcutAction.openTools.title, tools.shortcutAliases, after: "tools")
        add(tools.destinationKey, .system, keys, tools.destinationTitle, tools.destinationAliases, after: "tools")
        add("numbers", .system, keys, "本屏固定应用", "数字键 1–9", after: "pin-sets")

        add("tools", .tools, "", "启用小工具", "部件")
        add("clock", .tools, "时钟", "显示本地时间", "时区")
        add("seconds", .tools, "时钟", "显示秒数", "", after: "clock")
        add("weather", .tools, "按需使用", "天气", "城市")
        add("music", .tools, "按需使用", "音乐控制", "播放")
        add("audio", .tools, "按需使用", "声音输出", "音频 扬声器 输出设备")
        add("launcher", .tools, "按需使用", "应用启动器", "固定的应用")
        add("launcher-pins", .tools, "固定的应用", "添加应用", "启动器 移除", after: "launcher")
        return rows
    }()

    static func item(_ key: String) -> SettingsSearchItem? { items.first { $0.key == key } }

    static func item(on page: SettingsCategory?, titled title: String) -> SettingsSearchItem? {
        guard let page else { return nil }
        if page == .system && (title == "登录时启动尚未生效" || title == "无法读取登录项") { return item("login") }
        return items.first { $0.category == page && $0.title == title }
    }

    // Match every term, in any order. Rank exact labels before partial labels and paths.
    static func results(for query: String, in page: SettingsCategory? = nil) -> [SettingsSearchItem] {
        let terms = normalize(query).split(whereSeparator: \.isWhitespace)
        guard !terms.isEmpty else { return [] }
        let phrase = terms.joined()
        var exact = [SettingsSearchItem](), titles = [SettingsSearchItem](), others = [SettingsSearchItem]()
        for row in searchable where page == nil || row.item.category == page {
            guard terms.allSatisfy({ row.text.contains($0) }) else { continue }
            if row.title == phrase { exact.append(row.item) }
            else if terms.allSatisfy({ row.title.contains($0) }) { titles.append(row.item) }
            else { others.append(row.item) }
        }
        return exact + titles + others
    }

    private static let searchable = items.map { item in
        let title = normalize(item.title).filter { !$0.isWhitespace }
        return (item: item, title: title, text: title + " " + normalize(item.path + " " + item.aliases))
    }

    private static func normalize(_ text: String) -> String {
        text.folding(options: [.widthInsensitive, .caseInsensitive], locale: Locale(identifier: "zh_CN"))
    }
}

enum SettingsSearchStyle {
    static let prefix = "dockecho.settings."
    static let customLimitID = "dockecho.input.custom-limit"
    static let highlightTime: TimeInterval = 1.8
    static let highlightStroke: CGFloat = 2
    static let highlightFill: CGFloat = 0.10
    static let field = "搜索设置"
    static let help = "按 ⌘F 搜索，空格组合关键词。用上下方向键选择，回车定位，Esc 取消。"
    static let results = "设置搜索结果"
    static let scope = "设置搜索范围"
    static let scopes = ["全部", "本页"]
    static let empty = "没有匹配的设置"
    static let queryDelay: TimeInterval = 0.32
    static let selectionDelay: TimeInterval = 0.12
    static let resultHeight: CGFloat = 48
    static let inset: CGFloat = 4

    static func feedback(scope: Int, rows: [SettingsSearchItem], selected: Int) -> String? {
        guard scopes.indices.contains(scope) else { return nil }
        let range = scopes[scope]
        if rows.isEmpty { return "\(range)，\(empty)。" }
        guard rows.indices.contains(selected) else { return nil }
        let item = rows[selected]
        let destination = [item.announcementTitle, item.category?.rawValue, item.section]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "，")
        return "\(range)，共 \(rows.count) 项。第 \(selected + 1) 项，\(destination)。"
    }
}
