# 第 2 项 · 项目启动组

本地候选，基线 `546c9f3`。在 **最近项目 → 项目启动组** 开启。菜单栏和副本里的访达右键菜单共用一个面板。**切换组不启动资源**，点 **打开这组** 才打开勾选项。可单独打开一行，也可只重试仍勾选的失败项。见[中文使用指南](../../../docs/settings.md)与[验证日志](evidence/verification.log)。未安装、推送或发布。

## 双入口与独立收件

2026-12-13（北京时间），macOS 26.5，Apple Silicon，Swift 6.3。用[检查程序](main.swift)与[独立接收器](Receiver.swift)在临时路径和独立偏好域验证。

| 步骤 | 实际收件 | 核对结果 |
| --- | ---: | --- |
| 保存、退出，再由另一进程读取 | 0 | 两组、组名、当前组、五个条目和四个勾选都保留 |
| 菜单栏选“书展布置”，从访达副本进入，切走再切回 | 0 | 复用同一面板和选择 |
| 点“打开这组” | 4 | 选定编辑器分别收到工作区和提纲；目录接收器核对“海报”；日历不带文档 |
| 移走“提纲.txt”，再点“打开这组” | 3 | 其余三项各一次；仅提纲报错 |
| 原件放回，点“只重试失败项” | 1 | 仅提纲；成功项未重开 |
| 关闭开关 | 0 | 面板收起，菜单入口隐藏或移除 |

- 两份“编辑器.app”同名且标识相同。八次收件分别核对进程、自身安装目录、包标识、请求路径、文档内容或目录标记；未勾选的另一份编辑器收件为零。
- **边界**：检查程序调用正式菜单、向离屏访达图标提供右键事件，使用原生选择器和按钮。在 `ApplicationTarget.Submit` 处改接自建进程，直接运行样本包内的接收器。目录由独立代理核对系统访达路径和包标识，并读取临时目录标记。未让访达开窗，未调用真实 Launch Services 投递。这不证明系统在同标识另一份应用已运行时的路由，也不证明第三方会加载工作区、打开所需窗口或接受每种文档。系统选取面板、真实前台键盘操作、物理双屏和 12.3 实机未验证。
- **回归**：定向及相邻 47/47，其中新增 12 项。覆盖改名结束编辑、增删、重复点击、单项、损坏偏好、文件及安装替换、回调错误或迟到、同名、窄宽、焦点顺序和面板 Esc。Debug、Release 各 196/196，与登记的 197 项逐名比对，仅跳过会激活真实窗口的 `CustomLimitWindowTests`。以上数字不相加。Release 构建通过，arm64，最低 macOS 12.3。

## AppKit 实绘

使用 `NSView.cacheDisplay` 离屏渲染，未抓取桌面。图中均为样本名称，材质不含真实桌面背景，非活动窗口的开关呈灰色。

| 画面 | 浅色 | 深色 |
| --- | --- | --- |
| 设置，含同名目录与未勾选文件 | [552 × 466](evidence/settings-light.png) | [372 × 481，长组名](evidence/settings-dark.png) |
| 启动面板 | [446 × 394，启动前](evidence/panel-light.png) | [344 × 484，单项失败](evidence/panel-dark.png) · [320 × 244，滚动区](evidence/panel-compact.png) |

## 数据、打开方式与演示保护

- 默认 `launchGroupsEnabled=false`。`DockPanels` 共用一份 `LaunchGroupStore`。`launchGroups.v1` 在本机偏好保存组和条目 ID、名称、当前组、勾选、资源路径和接收应用身份。不会保存执行状态。切组、重启或开关不会触发打开，不调整固定图标或已有窗口。
- `LaunchTarget` 复用 `ProjectTarget`、`FileTrayItem`、`PinnedApplication` 和 `ApplicationTarget`。核对本地路径、卷与文件号、安装包及主程序身份。项目和文件用选定应用；目录固定系统访达；应用项只启动该安装。通过 `NSWorkspace.open(_:withApplicationAt:configuration:)` 或 `openApplication(at:configuration:)` 投递，不设置参数或自定义 Apple 事件，禁止运行中应用替代和自动弹窗，不按名称或标识另找应用。
- 投递前和回调后再核对。回调应用不符、资源被替换或系统报错均单列失败；无法撤回系统已收到的请求。30 秒未确认不自动重试。按条目和批次隔离迟到回调；相同组的同一动作在系统双击间隔内去重。对已打开的内容或第三方应用自身行为不作保证。
- **尚未接入演示保护。** `LaunchGroupSettings`、`LaunchGroupPicker`、`LaunchGroupEntries` 和删除确认框可能显示组名、资源名、父目录及应用名；悬停提示或辅助功能标签还可带路径。后续应在 `AppDelegate.refreshCommands`、`IconsView.menu(for:)` 和 `LaunchGroupPanel.show` 统一判断，保护生效时调用 `LaunchGroupPanel.close` 并遮蔽设置、弹窗和辅助信息。现在暂停预览不会隐藏这些内容。

## 取舍与复验

- 初始菜单测试找不到启动组入口。补齐双入口后，改用共用的原生设置按钮、弹出列表和勾选框验证操作；面板本地处理 Esc，避免依赖某个 SwiftUI 子控件持有焦点。窄窗比较滚动视口、文档宽高和可见控件，不用隐藏滚动条的旧位置判断越界。
- [Workspaces](https://www.apptorium.com/workspaces) 只参考分组、随组打开和单项打开。[Setpiece 的 AppLauncher](https://github.com/ChiFungHillmanChan/setpiece/blob/4d77ba6a8e0e9bf013ee7c2fed1c6ad52210dbcc/SceneApp/SceneApp/Workspace/AppLauncher.swift)（Hillman Chan，[MIT](https://github.com/ChiFungHillmanChan/setpiece/blob/4d77ba6a8e0e9bf013ee7c2fed1c6ad52210dbcc/LICENSE)）只参考成组操作，不按包标识选安装或退出应用。没有复制第三方代码、资产或引入依赖。按 [Emil](https://github.com/emilkowalski/skills/blob/main/skills/emil-design-eng/SKILL.md) 和 [Apple 设计建议](https://github.com/emilkowalski/skills/blob/main/skills/apple-design/SKILL.md) 使用系统字体、原生材质、勾选和焦点状态，不加等待动画。

在工作树根目录运行。检查程序使用独立临时目录；截图重绘到 `.build/launch-groups/`。

```sh
bash .scratch/dockecho-suite/launch-groups/check.sh
(
  set -e
  d="$PWD/.build/launch-groups-7654987293"
  mkdir -p "$d/home" "$d/tmp"
  export CFFIXED_USER_HOME="$d/home" HOME="$d/home" TMPDIR="$d/tmp/"
  swift test list
  DOCKECHO_CAPTURE_GROUPS=1 swift test -j 4 --filter 'Launch(Target|Group(Store|Menu|Settings))Tests|AppCommandsTests|ProjectMenu(Settings)?Tests|FileDropSafetyTests|DockFileDropTests|Tool(Panel|Launcher|Interface)Tests|Settings(Navigation|Suite|Components)Tests|VSCodeMenuTests|PreviewPrivacySettingsTests'
  DOCKECHO_CAPTURE_GROUPS=1 swift test -j 4 --skip CustomLimitWindowTests
  swift build -c release -j 4
  xcrun vtool -show-build .build/release/DockEcho
  swift test -c release -j 4 --skip CustomLimitWindowTests
)
```
