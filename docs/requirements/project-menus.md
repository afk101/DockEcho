# 项目和目录右键菜单：接入与验收

右键单击 DockEcho 的应用图标时，先显示带图钉的固定项，再显示最近项，最后保留原菜单。默认只有正式版 VS Code 读取历史。其余三个应用和固定功能需要分别开启。**数量设为 0 时，四个应用都不读取历史，仍能手动固定、打开和取消固定。**

## 接入设置中心

- 依赖 `132a42b` 的 [SettingsGroup 和 SettingsToggle](../../Sources/DockEcho/SettingsComponents.swift)。本工作树已包含该提交。主窗口侧栏、标签与焦点切换留给集成，不在这里新增入口。
- 在现有「最近项目」数量编辑器下方的滚动内容中加入 `ProjectMenuSettingsPage().defaultAppStorage(defaults)`。复用宿主传入的偏好域、内边距和滚动容器。数量编辑器仍负责快选、自定义、校验和保存。集成时请将其仅限 VS Code 的说明改成「每个已开启的应用最多显示多少个最近项」。
- [IconsView.menu(for:)](../../Sources/DockEcho/DockView.swift) 已在普通命令前调用 [addRecentProjects](../../Sources/DockEcho/ProjectMenu.swift)。正式运行使用 DockEcho 自己的 `UserDefaults.standard`；测试时可传入同一隔离域、合成历史和独立接收器。下一次右键即按新值建菜单，不需要观察器或重启。

[偏好常量](../../Sources/DockEcho/Constants/ProjectMenuPreference.swift) 与运行逻辑共用。以下键均属于 DockEcho：

| 键 | 默认值 | 作用 |
| --- | --- | --- |
| `vsCodeRecentProjectLimit` | 5 | 沿用旧键，0–500。每个应用在过滤、去重和排除固定项后单独取上限，最近的项目在组底。 |
| `projectMenuRecents.com.microsoft.VSCode` | 开 | 正式版 VS Code 最近项目。 |
| `projectMenuRecents.com.todesktop.230313mzl4w4u92` | 关 | Cursor 最近项目。 |
| `projectMenuRecents.com.apple.dt.Xcode` | 关 | Xcode 最近项目。 |
| `projectMenuRecents.com.apple.finder` | 关 | 访达最近访问的文件夹。 |
| `projectMenuPinning` | 关 | 总开关。关闭隐藏固定项和操作，不删除记录。 |
| `pinnedProjects.<应用包 ID>` | 空数组 | 各应用独立保存用户选定的本地绝对路径。取消固定只改自己的数组，不删除目标或改写历史。 |

用「固定项目…」或「固定文件夹…」手选，也可用「从最近使用中固定」。同名项补上足以区分的父目录；悬停提示完整路径。固定项不占最近名额。失效项不再出现在可打开的列表里，仍可从「取消固定」移除。如果取消固定后原始历史仍有该目标，它会回到最近组。

## 读取与打开的边界

1. DockEcho 只处理应用图标，核对被点击的 `.app`、包类型和标识。Cursor 还核对 `CFBundleName = Cursor`，避免将[复用同一标识的其他产品](https://forum.cursor.com/t/agents-window-missing-daemon-cjs-and-installing-grok-build-still-launches-cursor-app/180191)认作 Cursor。系统列表按标识记录，不能证明每条记录来自哪个安装副本。
2. 正式版 VS Code 仍按[既有版本与便携布局](vscode-recent-projects.md#已支持的历史布局)只读一个 SQLite 库，仅取本地文件夹和已保存的 `.code-workspace`。不查询系统书签，不回退到旧库。Insiders 不匹配。
3. Cursor 和 Xcode 只取 macOS 为该包标识保存的最近文档，**不把 Cursor 当成 VS Code 读取其私有数据库**。位置为 `~/Library/Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.ApplicationRecentDocuments/<小写包 ID>.<后缀>`。本实现只尝试一份：macOS 12 用 `sfl2`，13–15 用 `sfl3`，26 用 `sfl4`；其他版本不尝试。后缀仅用于选择候选，不能证明格式正确。
4. [书签读取器](../../Sources/DockEcho/ProjectHistory.swift) 限制为不超过 8 MiB 的普通归档文件，按允许的基础类型安全解档，只认根字典 `items` 数组里的 `Bookmark` 数据。Cursor 接受文件夹和 `.code-workspace`，Xcode 接受 `.xcodeproj`、`.xcworkspace` 目录包和 `Package.swift` 文件。系统未登记的项目不会自动出现，仍可手选固定。
5. 访达只通过 `CFPreferencesCopyValue` 取 `com.apple.finder` 的 `FXRecentFolders`，只认数组成员的 `file-bookmark` 数据和可访问目录。书签解析不显示界面、不挂载卷、不隐式开启安全作用域。远程、失效、拒读或无法辨认的项会跳过。没有可靠历史时保留固定功能和普通命令，不扫描目录、不请求额外权限、不写回。
6. 点击时，DockEcho 重新核对目标类型、文件身份、访问权限及应用包信息。通过后把目标 URL 和所点应用包 URL 交给 [AppKit 的 NSWorkspace.open](https://developer.apple.com/documentation/appkit/nsworkspace/open%28_%3Awithapplicationat%3Aconfiguration%3Acompletionhandler%3A%29)。应用自行决定如何展示项目。失败时提示，不改用默认关联或同名目标。

## 验收范围

在仓库根目录执行。以下命令仅为当前子进程指定隔离偏好目录：

```sh
(
    set -e
    mkdir -p "$PWD/.build/project-test-home"
    export CFFIXED_USER_HOME="$PWD/.build/project-test-home" HOME="$PWD/.build/project-test-home"
    swift test --filter 'VSCode(History|Menu)Tests|RecentProjectPreferenceTests|ProjectMenu(Settings)?Tests|SettingsComponentsTests'
    swift build -c release
)
```

- [正式版菜单测试](../../Tests/DockEchoTests/VSCodeMenuTests.swift) 从 DockWindow 的合成右键事件进入。SQLite 和两份合成文档归档都先回设访问时间，再用正数上限作对照。0 时访问时间不变，开启后更新；访达用偏好调用次数核对。固定项在 0 时仍可用。
- [菜单测试](../../Tests/DockEchoTests/ProjectMenuTests.swift) 交叉验证独立开关、缺失、损坏、未知、远程、拒读、同名、失效和重复目标。固定与取消后重建菜单，归档字节未变。四个独立接收器按 B、A 顺序各读取两个同名目标，核对包 ID、包路径、目标路径和内容标记。接收器通过独立进程直接运行，不注册到系统，不调用真实应用。菜单展开后替换目标、撤销权限或替换应用标识，都不能交付。
- [设置页测试](../../Tests/DockEchoTests/ProjectMenuSettingsTests.swift) 在不显示的面板内实际切换五个原生开关，用同一隔离域新建页面，验证浅色 340 pt、深色 520 pt、旧数量和开关状态。另用三个独立进程检查固定、重开后取消、再次重开，固定项数量为 1、1、0，访达历史读取均为 0。

**仍待集成验收**：本轮未读取日常历史或启动正式应用。旧系统后缀与 Cursor 只用合成样本验证；Xcode、访达沿用前序确认的键名，本轮未复查真实归档。系统私有格式、登记顺序及可读性不作跨版本保证。

请在专用测试账户或隔离环境接入设置页后，逐个应用用系统选取面板固定、取消并重启；在应用运行与退出两种状态下，分别点击同名项目和工作区，通过实际窗口内容、两个根目录及标记文件核对 AppKit 最终交付。再检查访达所在目录、权限不足时的普通菜单、主副屏菜单锚点及设置页键盘焦点。不要用启动回调代替窗口内验收。
