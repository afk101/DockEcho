# 登录、更新与全局快捷键接线

`SystemSettingsGroups` 提供三个中文设置组，适用于 macOS 12.3 及以上。主设置侧栏、`AppDelegate` 和两个业务动作由后续集成接入。本模块不操作系统 Dock，不安装更新，也不创建暂存窗口。

## 生命周期

在主线程保存同一组对象。把 `groups` 放进设置详情的滚动区域，或分别使用 `LoginItemSettingsGroup`、`ReleaseSettingsGroup` 和 `ShortcutSettingsGroup`。

```swift
let login = LoginItemSettings(service: .system)
let updates = ReleaseSettings()
let shortcuts = DockEchoShortcuts(defaults: .standard)
let groups = SystemSettingsGroups(login: login, updates: updates, shortcuts: shortcuts)
```

1. 应用完成启动后，先在 `NotificationCenter.default` 订阅下表的两条通知，再调用一次 `shortcuts.start()`。此时才读取已保存的键并按需注册；重复调用不会重复注册。
2. 打开设置只展示状态。启动组在出现和应用恢复活跃时重新读取系统状态。如果复用隐藏的窗口，显示前再调用 `login.refresh()` 和 `shortcuts.refreshFileTray()`。切页或关闭设置时取消录制，不停止已启用的快捷键。
3. 应用退出或销毁接收端前调用 `shortcuts.stop()`，再移除两条通知的订阅。停止会撤销注册、移除偏好观察、结束录制，不会删除保存值。

| 主线程通知（`object` 为 `nil`） | 接收端动作 |
| --- | --- |
| `.dockEchoToggleCopiesRequested`（`DockEcho.toggleCopiesRequested`） | 只切换 DockEcho 副本的显示状态。 |
| `.dockEchoOpenFileTrayRequested`（`DockEcho.openFileTrayRequested`） | 从 `userInfo?[ShortcutConstants.displayIDKey] as? CGDirectDisplayID` 读取 `displayID`。确认暂存仍开启，用 `ScreenGeometry.screen(withID:)` 找到屏幕后打开共享暂存；屏幕已移除就忽略。 |

快捷键触发时才按鼠标位置查显示器。没有匹配的屏幕或有效 ID 时不发暂存通知，也不回退到主屏。

## 状态来源与默认值

- **登录时启动**：macOS 13 起，DockEcho 在用户切换时调用 `SMAppService.mainApp.register()` 或 `unregister()`。系统负责持久化。启动不改用户选择，也不写一个可能失真的本地布尔值。仅 `enabled` 显示已开启；`notRegistered` 为关闭，`requiresApproval` 提供系统登录项入口和撤销申请，`notFound` 或未知状态提示不可用。写入失败也重新读取状态。macOS 12.3–12.x 仅提供“用户与群组”入口，深链接失败时尝试打开 Accounts 面板。
- **手动更新**：当前版本来自应用包的 `CFBundleShortVersionString`（`build.sh` 写入），未打包时回退到 `ReleaseConstants.fallbackVersion`，当前为 `1.2.2`。点“检查更新”才向 `https://github.com/afk101/DockEcho/releases/latest` 发无 Cookie 的 HEAD 请求。只接受同仓库的 `/releases` 或 `/releases/tag/vX.Y.Z` 精确地址。前者返回 200 表示暂无正式版，后者按数字比较版本，区分已最新和有更新；网络失败、其他状态码或不受信的跳转显示检查失败。点“查看发布页…”再确认后才由浏览器打开仍匹配的正式版页面。
- **快捷键**：`shortcutToggleCopies` 和 `shortcutOpenFileTray` 是两个独立的 UserDefaults 键，值为 `ShortcutPreference` 的 JSON 数据（物理键码、Carbon 修饰键掩码、`enabled`）。缺失或无效默认不注册。关闭保留组合，删除移除记录。录制要求至少两个修饰键加字母、数字或空格，按美式物理键位显示。按 Esc、Tab、失焦或离开设置取消；单按删除键清除。
- **暂存联动**：只读已有的 `fileTrayEnabled`。未设置且未注册默认值时按关闭处理。暂存设置与快捷键应使用同一个 UserDefaults 实例。开关变化会触发观察；写入后需要立即同步时可直接调用 `refreshFileTray()`。关闭仅释放暂存快捷键，重新开启时只恢复原来启用的组合。
- **冲突与释放**：录制按钮只接收本窗口焦点事件。运行时按需用 `CopySymbolicHotKeys` 检查系统组合，再用 `RegisterEventHotKey` 申请独占注册，不监听所有键盘输入，不申请辅助功能或输入监控。先拿到新注册才替换旧注册并保存。录制冲突时旧键保持生效；重启或恢复时冲突则保留记录、提示未生效，解除占用后可关闭再开启或重新录制。注销最后一个键时移除应用事件处理器。应用自己的菜单命令和其他应用预先截走的组合不一定能被系统枚举。

## 验证范围

```sh
swift test -c release --filter 'LoginItemSettingsTests|ReleaseCheckTests|ReleaseSettingsTests|DockEchoShortcutsTests|ShortcutKeyTests|ShortcutRecorderTests|SettingsComponentsTests|RecentProjectPreferenceTests'
swift build -c release
xcrun vtool -show-build .build/release/DockEcho
```

自动测试使用独立偏好域、替身登录项和注册器、可控 HTTP 响应与独立通知接收器。按键样本直接交给未显示的 AppKit 窗口或按钮，不向系统发送事件。明暗模式分别检查窄、宽设置组。它们不证明真实登录或系统热键已通过。

后续在隔离账号或测试机验证：

1. 用签名应用在 macOS 13+ 验证登录项的注册、拒绝、批准、撤销、重新登录和外部变更；在 12.3 验证旧版面板入口。
2. 接入主设置页后，确认不点击就没有请求，手动检查的实际跳转符合白名单。取消不打开浏览器，确认只打开对应发布页。
3. 在没有额外输入权限的测试机上验证两条真实快捷键、系统占用和冲突回退。用两块屏幕检查副本切换、跟随鼠标的暂存入口、暂存开关、重启恢复及退出释放。
