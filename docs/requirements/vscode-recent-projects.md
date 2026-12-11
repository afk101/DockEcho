# 需求回放：在 DockEcho 的 VS Code 右键菜单显示最近项目

状态：待确认修订版

## 我理解你要解决的问题

**你已明确：** 在 macOS 上右键单击 DockEcho 的 VS Code 图标时，你想直接看到最近使用的项目。截图顶部每一行都是一个项目；底部的「显示最近使用的项目」是另一条系统命令。只加底部命令，不能满足看到具体项目的需求。

本次只完善正式版 VS Code 的右键菜单。菜单显示在点击的 DockEcho 图标旁。

## 现状事实：今天右键时发生什么

- **DockEcho 自己画菜单。** 在基线 `4a620a9`，[IconsView.menu(for:)](../../Sources/DockEcho/DockView.swift#L535-L559) 根据点击位置找到图标，建立含 Show 或 Open、Show in Finder 等操作的菜单，没有项目历史。[DockModel](../../Sources/DockEcho/DockModel.swift#L97-L111) 的 `recent-apps` 列的是应用，不是这个应用打开过的项目。[应用图标](../../Sources/DockEcho/DockModel.swift#L51-L74)保留应用类型、应用包 URL 和标识，可用 `.app` 加 `com.microsoft.VSCode` 区分正式版，不必按显示名称猜。
- **真 Dock 的菜单由系统显示。** [RealDock.swift](../../Sources/DockEcho/RealDock.swift#L46-L59) 已能在有辅助功能权限时找到真 Dock；[图标识别](../../Sources/DockEcho/RealDock.swift#L82-L100)能读到应用包和所在屏幕。第一轮在本机退出 VS Code Stable 1.121.0（源码 `f6cfa2e`，Electron 39.8.8）后，对真图标执行 `AXShowMenu`，菜单出现在**真 Dock 所在屏**。顶部有 5 个系统登记的文件夹，最近的在这组底部；5 是这次看到的数量，不是系统固定上限。底部另有 `SHOW_RECENTS`（「显示最近使用的项目」）。当时只展开再取消，没点这条命令，也没点项目；命令的画面和打开项目后的窗口都未经实测。
- **项目是谁登记的。** [VS Code 的历史服务](https://github.com/microsoft/vscode/blob/f6cfa2ea2403534de03f069bdf160d06451ed282/src/vs/platform/workspaces/electron-main/workspacesHistoryMainService.ts#L454-L510)先请 Electron 清空该应用登记给系统的最近列表，再从 VS Code 历史筛出仍存在的本地工作区、文件夹和文件，分组反向登记，使最近项靠近菜单底部。[Electron 39.8.8 的 macOS 实现](https://github.com/electron/electron/blob/v39.8.8/shell/browser/browser_mac.mm#L164-L185)把 URL 交给 Apple 的 `NSDocumentController` 登记。另一路 [VS Code 自建 Dock 菜单](https://github.com/microsoft/vscode/blob/f6cfa2ea2403534de03f069bdf160d06451ed282/src/vs/platform/menubar/electron-main/menubar.ts#L290-L299)在该版本添加的是「新建窗口」，不负责生成顶部项目行。
- **VS Code 自己的历史不等于系统列表。** [该版本的读写代码](https://github.com/microsoft/vscode/blob/f6cfa2ea2403534de03f069bdf160d06451ed282/src/vs/platform/workspaces/electron-main/workspacesHistoryMainService.ts#L247-L274)使用应用共享存储。本机只读核对在 `~/.vscode-shared/sharedStorage/state.vscdb` 的 `ItemTable` 命中 `history.recentlyOpenedPathsList`；检查过的旧库没有命中。记录分为文件夹 `folderUri`、已保存工作区 `workspace.configPath`、文件 `fileUri`。库的位置与格式可能随版本、自定义数据目录而变；系统的 `sfl4` 也是私有格式。两者都不是承诺稳定的跨应用接口。

## 已选定的行为

1. **菜单显示在点击处。** 右键单击正式版 VS Code 图标时，DockEcho 在该图标旁展开自己的菜单。项目组位于现有操作上方。
2. **遵守系统对最近项目的设置。** 系统清空或关闭最近项目后，DockEcho 隐藏项目组，即使 VS Code 仍保存历史。只有能确认某条历史记录当前允许显示时，才显示该条。无法可靠判断时，隐藏项目组。目前还需验证如何得到可靠的系统状态或条目证据。
3. **最多显示五个项目。** 候选项是仍存在的本地文件夹和已保存的 `.code-workspace`。从可显示的候选项中取最近五项，按从旧到新排列，最新项在组底。普通文件、远程地址、未保存的工作区及底部系统命令「显示最近使用的项目」均不在范围内。

## 操作与失败表现

1. **右键才读。** 仅匹配正式版应用图标；不用启动 VS Code 来列历史。只读已识别的历史来源，按 VS Code 的最近使用顺序取数，不按文件修改时间猜。解析本地 URL、检查类型及是否存在，再按完整目标去重。显示同名项目时补上足以区分的父目录；名称中的空格原样显示。现有菜单操作留在项目组下方。
2. **点到哪一项，就交付哪个 URL。** DockEcho 复核目标仍存在，把选中项目的 URL 和被点击的 VS Code 应用包 URL 一并传给 [Apple AppKit 的 NSWorkspace.open](https://developer.apple.com/documentation/AppKit/NSWorkspace/open%28_%3AwithApplicationAt%3Aconfiguration%3AcompletionHandler%3A%29)。AppKit 负责向指定应用交付请求，必要时启动它；VS Code 负责打开文件夹或解析工作区，决定复用还是新建窗口。成功回调只说明系统处理了请求，最终必须在 VS Code 核对实际打开的项目。不走默认文件关联，不拼接命令行，也不要求窗口跟菜单在同一屏。
3. **没有可显示的项目，保留原菜单。** 无历史、库不存在、读取被拒、库不可读或整体格式无法识别时，不显示项目组或多余分隔线。单条格式不明、目标已删除或不可访问，只跳过该项；不请求全盘访问，不扫描用户目录，不写回或复制项目历史。若在菜单展开后目标才消失，不交给别的应用、不打开同名项目；提示目标不可用。AppKit 返回失败时提示未能用 VS Code 打开。

## 可以怎样验收

实现后使用专设的示例项目验收。

| 场景 | 可观察结果 |
| --- | --- |
| 点击图标与真 Dock 位于同一屏、不同屏，各试一次 | 菜单始终贴着点击的图标，另一屏不弹出菜单。 |
| VS Code 运行与完全退出，各右键一次，再点一个项目 | 只右键时不为列清单而启动应用；点项目后，由正式版 VS Code 显示选中项目的内容。以可区分的标记文件核对，不以窗口出现或回调成功代替。 |
| 按顺序打开示例甲、乙、丙，再打开甲 | 组内从上到下为乙、丙、甲，甲仅一行；超过五个合格项目时保留最近五个。 |
| 两个父目录各含同名文件夹「演示」，另有「Design Lab」 | 菜单能辨认两个「演示」的父目录。依次点选，窗口内标记对应各自路径；带空格的文件夹作为一个完整目标打开。 |
| 历史同时含本地文件夹、保存的多根 `.code-workspace`、普通文件、远程记录及已删除目录 | 只列前两类；选工作区后核对示例的两个根，而不只看窗口标题或其中一个文件夹。 |
| 空历史、权限拒绝、未知格式，或项目在点击前消失 | 无可用条目时仍能操作原菜单；一条失效不影响其他项。点击后不误开替代项目，不弹全盘访问请求。 |
| 分别清空和关闭系统最近项目，再右键。另测系统状态无法可靠判断 | 即使 VS Code 仍保存历史，菜单只显示原有操作。重新启用后，只有能确认允许显示的近期记录才进入项目组。菜单没有底部系统命令。 |
| 右键另一个应用或 VS Code Insiders | 与改动前的菜单一致，不插入正式版 VS Code 的项目。 |

请审阅修订版并回复确认或修改意见。
