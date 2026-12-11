# 需求回放：VS Code 最近项目与 DockEcho 配置中心

状态：已确认

## 我理解你要解决的问题

**你已明确：** 在 macOS 上右键单击 DockEcho 的 VS Code 图标时，你想直接看到最近使用的项目。截图顶部每一行都是一个项目；底部的「显示最近使用的项目」是另一条系统命令。只加底部命令，不能满足看到具体项目的需求。

菜单显示在点击的 DockEcho 图标旁，项目列表只用于正式版 VS Code。你也希望 DockEcho 有自己的配置中心，首期可以在这里调整菜单最多显示多少个项目。

## 基线与来源

- **DockEcho 自己画菜单。** 在基线 `4a620a9`，[IconsView.menu(for:)](../../Sources/DockEcho/DockView.swift#L535-L559) 根据点击位置找到图标，建立含 Show 或 Open、Show in Finder 等操作的菜单，没有项目历史。[DockModel](../../Sources/DockEcho/DockModel.swift#L97-L111) 的 `recent-apps` 列的是应用，不是这个应用打开过的项目。[应用图标](../../Sources/DockEcho/DockModel.swift#L51-L74)保留应用类型、应用包 URL 和标识，可用 `.app` 加 `com.microsoft.VSCode` 区分正式版，不必按显示名称猜。
- **真 Dock 的菜单由系统显示。** [RealDock.swift](../../Sources/DockEcho/RealDock.swift#L46-L59) 已能在有辅助功能权限时找到真 Dock；[图标识别](../../Sources/DockEcho/RealDock.swift#L82-L100)能读到应用包和所在屏幕。第一轮在本机退出 VS Code Stable 1.121.0（源码 `f6cfa2e`，Electron 39.8.8）后，对真图标执行 `AXShowMenu`，菜单出现在**真 Dock 所在屏**。顶部有 5 个系统登记的文件夹，最近的在这组底部；5 是这次看到的数量，不是系统固定上限。底部另有 `SHOW_RECENTS`（「显示最近使用的项目」）。当时只展开再取消，没点这条命令，也没点项目；命令的画面和打开项目后的窗口都未经实测。
- **项目是谁登记的。** [VS Code 的历史服务](https://github.com/microsoft/vscode/blob/f6cfa2ea2403534de03f069bdf160d06451ed282/src/vs/platform/workspaces/electron-main/workspacesHistoryMainService.ts#L454-L510)先请 Electron 清空该应用登记给系统的最近列表，再从 VS Code 历史筛出仍存在的本地工作区、文件夹和文件，分组反向登记，使最近项靠近菜单底部。[Electron 39.8.8 的 macOS 实现](https://github.com/electron/electron/blob/v39.8.8/shell/browser/browser_mac.mm#L164-L185)把 URL 交给 Apple 的 `NSDocumentController` 登记。另一路 [VS Code 自建 Dock 菜单](https://github.com/microsoft/vscode/blob/f6cfa2ea2403534de03f069bdf160d06451ed282/src/vs/platform/menubar/electron-main/menubar.ts#L290-L299)在该版本添加的是「新建窗口」，不负责生成顶部项目行。
- **VS Code 自己的历史不等于系统列表。** [该版本的读写代码](https://github.com/microsoft/vscode/blob/f6cfa2ea2403534de03f069bdf160d06451ed282/src/vs/platform/workspaces/electron-main/workspacesHistoryMainService.ts#L247-L274)使用应用共享存储。本机只读核对在 `~/.vscode-shared/sharedStorage/state.vscdb` 的 `ItemTable` 命中 `history.recentlyOpenedPathsList`；检查过的旧库没有命中。记录分为文件夹 `folderUri`、已保存工作区 `workspace.configPath`、文件 `fileUri`。库的位置与格式可能随版本、自定义数据目录而变；系统的 `sfl4` 也是私有格式。两者都不是承诺稳定的跨应用接口。

- **原系统设置入口打开 macOS 设置。** DockEcho 菜单栏里的 `Dock Settings…`（⌘,）打开「桌面与程序坞」。DockEcho 已有通过 `UserDefaults.standard` 保存自身偏好的做法。新增的数量上限属于 DockEcho。 [菜单入口](../../Sources/DockEcho/AppDelegate.swift#L44-L88) · [偏好保存](../../Sources/DockEcho/DockController.swift#L226-L233)
- **VS Code 登记的数量与 DockEcho 显示上限各自独立。** 本机核对的 VS Code 1.121.0 最多保存 500 条文件夹和工作区历史，向系统重新登记时最多提交 7 个项目。系统实际允许的条目可能更少。DockEcho 从 VS Code 自身的历史取数，其上限不取决于系统登记的数量。 [保存上限](https://github.com/microsoft/vscode/blob/f6cfa2ea2403534de03f069bdf160d06451ed282/src/vs/platform/workspaces/electron-main/workspacesHistoryMainService.ts#L118-L136) · [登记上限](https://github.com/microsoft/vscode/blob/f6cfa2ea2403534de03f069bdf160d06451ed282/src/vs/platform/workspaces/electron-main/workspacesHistoryMainService.ts#L454-L510)

## 已选定的行为

1. **菜单显示在点击处。** 右键单击正式版 VS Code 图标时，DockEcho 在该图标旁展开自己的菜单。项目组位于现有操作上方。
2. **采用正式版 VS Code 自身的最近历史。** macOS 清空或关闭系统最近项目，不影响此菜单。要在 DockEcho 隐藏项目并停止读取，请将上限设为 0。不要查询系统列表、解析系统书签或唤起真 Dock。
3. **按设置限制项目数量。** 候选项是仍存在的本地文件夹和已保存的 `.code-workspace`。按设置的上限从可显示的候选项中取最近的项目，按从旧到新排列，最新项在组底。普通文件、远程地址、未保存的工作区及底部系统命令「显示最近使用的项目」均不在范围内。

## DockEcho 配置中心

- **你已明确**：提供 DockEcho 自己的配置中心，首项设置用于调整正式版 VS Code 最近项目的显示数量。设置中心使用中文，保留 DockEcho 和 VS Code 等品牌名。左栏列出分类，首版仅有「最近项目」且默认选中；右栏显示正式版 VS Code 的项目数量设置。窗口标题、分类、字段、说明和关闭选项均用中文。界面设计遵循 Emil Kowalski 的设计技能，成品需要有清晰的视觉层级和细致的交互反馈。
- **菜单入口**：在 DockEcho 菜单栏菜单加入「DockEcho 设置…」。重复打开时将同一窗口带到前台。原 macOS 设置入口及其快捷键沿用现状。
- **数量、保存和生效方式**：可快选 `0–7、10、15、20`，也可在「自定义数量」输入 `0–500` 的整数。首次使用默认 `5`，原有设置继续生效。`0` 关闭项目组并跳过历史读取。快选立即自动保存；手输只在回车、移开焦点或关闭窗口时提交，不保存输入到一半的数字。空值、小数、负数、溢出或超范围均提示有效范围并保留上次有效值。下一次右键使用新值，重启后继续使用。实际显示数量取设置上限和合格项目数的较小值。
- **设计要求**：实现前阅读 [emil-design-eng](https://github.com/emilkowalski/skills/blob/8191efe18fc813cc77854c0b7dc10960d18130fa/skills/emil-design-eng/SKILL.md)，结合 [apple-design](https://github.com/emilkowalski/skills/blob/8191efe18fc813cc77854c0b7dc10960d18130fa/skills/apple-design/SKILL.md) 落到 macOS。用系统字体、清晰的标题和标签、统一间距及对齐突出数量控件。当前值和 `0` 的含义应一眼可见。浅色和深色模式均须清楚可读。键盘焦点及控件反馈清晰，数值变化时布局稳定。动效仅用于表达状态，遵守系统「减少动态效果」设置。

## 操作与失败表现

1. **右键才读。** 仅匹配正式版应用图标；不用启动 VS Code 来列历史。按被点击的正式版及其已知存储布局只读一个库；所选库缺失、已清空、拒读或损坏时，不回退旧库或备份。按 VS Code 的最近使用顺序取数，不按文件修改时间猜。解析本地 URL、检查类型及是否存在，再按完整目标去重。显示同名项目时补上足以区分的父目录；名称中的空格原样显示。现有菜单操作留在项目组下方。
2. **点到哪一项，就交付哪个 URL。** DockEcho 复核目标仍存在，把选中项目的 URL 和被点击的 VS Code 应用包 URL 一并传给 [Apple AppKit 的 NSWorkspace.open](https://developer.apple.com/documentation/AppKit/NSWorkspace/open%28_%3AwithApplicationAt%3Aconfiguration%3AcompletionHandler%3A%29)。AppKit 负责向指定应用交付请求，必要时启动它；VS Code 负责打开文件夹或解析工作区，决定复用还是新建窗口。成功回调只说明系统处理了请求，最终必须在 VS Code 核对实际打开的项目。不走默认文件关联，不拼接命令行，也不要求窗口跟菜单在同一屏。
3. **没有可显示的项目，保留原菜单。** 无历史、库不存在、读取被拒、库不可读或整体格式无法识别时，不显示项目组或多余分隔线。单条格式不明、目标已删除或不可访问，只跳过该项；不请求全盘访问，不扫描用户目录，不写回或复制项目历史。若在菜单展开后目标才消失，不交给别的应用、不打开同名项目；提示目标不可用。AppKit 返回失败时提示未能用 VS Code 打开。

## 可以怎样验收

使用独立的正式版 VS Code 测试配置、历史位置和示例项目验收，不覆盖日常应用、真实历史或系统设置。

| 场景 | 可观察结果 |
| --- | --- |
| 点击图标与真 Dock 位于同一屏、不同屏，各试一次 | 菜单始终贴着点击的图标，另一屏不弹出菜单。 |
| VS Code 运行与完全退出，各右键一次，再点一个项目 | 只右键时不为列清单而启动应用；点项目后，由正式版 VS Code 显示选中项目的内容。以可区分的标记文件核对，不以窗口出现或回调成功代替。 |
| 按顺序打开示例甲、乙、丙，再打开甲 | 组内从上到下为乙、丙、甲，甲仅一行；达到上限后保留最近的合格项目。 |
| 两个父目录各含同名文件夹「演示」，另有「Design Lab」 | 菜单能辨认两个「演示」的父目录。依次点选，窗口内标记对应各自路径；带空格的文件夹作为一个完整目标打开。 |
| 历史同时含本地文件夹、保存的多根 `.code-workspace`、普通文件、远程记录及已删除目录 | 只列前两类；选工作区后核对示例的两个根，而不只看窗口标题或其中一个文件夹。 |
| 空历史、权限拒绝、未知格式，或项目在点击前消失 | 无可用条目时仍能操作原菜单；一条失效不影响其他项。点击后不误开替代项目，不弹全盘访问请求。 |
| 只改变隔离的 VS Code 历史，清空或移走新库，并在旧库留下条目 | 只反映选定版本自己的历史；新库清空或缺失时不复活旧记录。菜单不依赖系统最近项目开关，也不含底部系统命令，无需更改全局设置。 |
| 从「DockEcho 设置…」连续打开两次 | 始终为同一个中文设置窗口。左栏只有选中的「最近项目」；右栏显示正式版 VS Code 的数量控件。原系统设置入口及快捷键不变。 |
| 首次打开设置，再将上限从 5 改成 6，关闭设置后重新右键 | 首次显示 5。若有至少 6 个合格项目，下次右键显示 6 个。若只有 2 个合格项目，上限为 7 时也只显示 2 个。 |
| 准备 30 个合格项目，依次快选 10、15、20，再手输 25 后回车 | 每次下一次右键分别显示最近 10、15、20、25 项。仅输入 2 尚未提交时，偏好保持原值。重启后仍显示 25。 |
| 上次有效值为 25，分别提交空值、负数、小数、501、溢出整数 | 每次都提示输入 0–500 的整数，设置与下次右键的项目数保持 25。 |
| 输入 500，项目只有 30 个；再设为 0 | 先显示全部 30 项，随后不显示项目组，也不读历史。 |
| 设为 0，再退出并重启 DockEcho | 设置仍显示 0，右键只显示原有操作。改回 5 后，下次右键恢复显示符合条件的项目。 |
| 在浅色和深色模式打开设置，用键盘调整数值，再启用「减少动态效果」检查 | 标题、标签和当前值清晰可读；焦点可见，调整数值时界面位置稳定，系统减少动效偏好生效。实现后提供两种模式的截图供审阅。 |
| 右键另一个应用或 VS Code Insiders | 与改动前的菜单一致，不插入正式版 VS Code 的项目。 |

## 已支持的历史布局

仅对标识为 `com.microsoft.VSCode` 的应用包，从其版本选择一个只读 SQLite 库。未核实的版本不套用相邻版本的规则。

| 正式版 | 默认库（相对于用户主目录） | 应用旁有 `code-portable-data` 的便携版（相对于该目录） |
| --- | --- | --- |
| 1.100–1.117 | `Library/Application Support/Code/User/globalStorage/state.vscdb` | `user-data/User/globalStorage/state.vscdb` |
| 1.118–1.121 | `.vscode-shared/sharedStorage/state.vscdb` | `shared-data/sharedStorage/state.vscdb` |

[1.117 的历史服务](https://github.com/microsoft/vscode/blob/1.117.0/src/vs/platform/workspaces/electron-main/workspacesHistoryMainService.ts)使用应用存储，[1.118](https://github.com/microsoft/vscode/blob/1.118.0/src/vs/platform/workspaces/electron-main/workspacesHistoryMainService.ts)已改为应用共享存储。两者均查询 `ItemTable` 的 `history.recentlyOpenedPathsList`。只识别回滚日志模式和 `entries` 记录，不尝试恢复数据库、读取备份或生成 WAL 辅助文件。支持上述约定位置，不扫描磁盘、进程参数或环境变量来寻找任意自定义数据目录。

## 隔离验收记录（正式版 1.121.0）

- 原安装版不替换。用保持微软签名的正式版应用副本及其独立便携目录，预置两个同名项目、带空格的项目和含两个根的工作区。测试前后，日常 VS Code 共享库和日常 DockEcho 可执行文件的 SHA-256 均未改变；系统最近项目设置未调整。
- 在运行的 release 测试副本中打开「DockEcho 设置…」，数量从默认 5 改为 6、再设为 0。使用同一测试偏好域的 DockWindow 下次右键分别生成 5、6、0 个项目。设为 0 时，样例数据库的访问时间保持不变；改回 5 后再次读取，同一数据库的访问时间随之更新。
- 在独立 AppKit 窗口中使用产品的 DockWindow 和 IconsView；图标旁出现原生菜单。两条同名项目分别显示为「demo — A」和「demo — B」。项目菜单动作可从退出状态启动便携版，也可交给运行中的同一副本；打开后，VS Code 内的实际目录和标记分别是 `A/demo`、`B/demo`、`Design Lab`。对弹出菜单中的 `Dual.code-workspace` 执行选择，VS Code 资源管理器截图显示 `RootOne`、`RootTwo` 和各自的标记文件，两个根的路径及文件内容也相符。
- 在旧测试库保留历史，分别清空、移走、损坏或禁止读取当前库；四次均只显示原来的菜单，没有额外分隔线。自动测试另覆盖非正式版标识、非应用图标、去重、过滤、排序、删除目标及其他既有 Dock 行为。
- 现场只有一块 1920 × 1080 屏幕。窗口和菜单使用真实 AppKit，不是双物理屏；**真实副屏的复制栏布局、与真 Dock 分屏时的位置仍未验收**。旧版本按上游源码和合成数据库核实，没有逐版本启动测试。
