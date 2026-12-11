# 正式版 VS Code 最近项目：菜单接入前验证

最新：[中文双栏设置窗口实测与截图](evidence/settings.md)。右键项目组仍未接入；见下方[系统读取路径核对](#系统读取路径核对)。

2026-12-11，北京时间 16:58–17:08；macOS 26.5（25F71），VS Code 1.121.0，产品基线 `d5ece21`。[已确认的需求](../../docs/requirements/vscode-recent-projects.md)。

**结论：还不能接入菜单。** 已区分「正常读到空列表」与「读取被拒」，但列表快照本身在两种情况下长得一样。没有验证系统允许显示的非空项目，也没有在独立用户下验证清空、关闭及重新启用。没有按文件名、VS Code 历史或旧缓存补项目，没有弹出真 Dock 菜单。

## 在本机重做只读检查

运行 [debug/source-preflight.sh](debug/source-preflight.sh)。它只查询 `com.microsoft.VSCode` 的系统列表；不解析书签、不打印目标、不写历史。第二个子进程被单独禁止连接 `sharedfilelistd` 和读取列表目录。前后两个子进程使用正常权限。此处的容量是**系统列表**属性，不是 DockEcho 的数量设置。

| 本次观测 | 服务端点查询 | SFL4 文件元数据 | 列表句柄 / 快照 | 容量 |
| --- | --- | --- | --- | --- |
| 正常 | 成功（0） | 可读 | 有 / 空 | 5 |
| 仅探针被拒 | 拒绝（1100） | EPERM（1） | 有 / 空 | 未返回 |
| 解除探针限制 | 成功（0） | 可读 | 有 / 空 | 5 |

不加限制却要求「被拒」的对照运行返回 1，不能把一次普通的空快照误算为拒绝测试。另一次只读检查确认 Stable 的 SFL4 归档中 `items` 当时也是空的，没有解析任何个人项目。AppKit 的 `NSDocumentController.recentDocumentURLs` 没有传入其他应用标识的参数；上表用的是 SharedFileList 的按应用列表符号，在本机 SDK 有导出、没有公开头文件声明。读到上限不代表任何具体 URL 可展示。最后一行只恢复了**读取权限**，不是重新启用系统最近项目。

## 设置键盘与动效

一次性测试应用直接编译产品的设置窗口、偏好和常量，使用独立 bundle ID 和偏好域，不激活应用。只向测试进程发送空格、↓、回车。实测原生选择菜单开始和结束跟踪，选项从 5 变为 6，发送一次 action；重新启动测试进程、重新打开设置仍选中 6。两次完整通过，前台应用未切换，测试偏好已清除。另一次菜单关闭但没有 action，仍是 5、未落盘；该次不算成功，不把共享桌面的键盘驱动加入回归套件。当前真实系统「减少动态效果」关闭，窗口取 `.default`；未改用户偏好，也未验开启时的实际画面。现有 Swift 测试 14/14 通过。

## 继续所需条件

本次仅有当前用户的图形会话；另一本机账户没有登录 GUI，未将它当作测试账户。常见虚拟机位置未找到已配置的本机 macOS 测试客体。只改 `HOME` 和 `CFFIXED_USER_HOME` 后，进程仍连接同一用户的列表服务（端点可达，Stable 容量仍为 5），所以没有用临时主目录去清空或关闭系统历史。

需要可登录的专用 macOS 测试用户，或可回滚且有图形会话的本机 macOS 测试客体。只用合成文件夹和已保存工作区：先记录正常时每个完整目标，再分别清空、关闭、模拟不可读和重新启用，并保持 VS Code 应用内历史作为对照。正向条目和这些状态都能判定后才接入菜单。实际双屏位置、选中项目及多根工作区打开结果、运行/退出、无历史和 5/6/0 下次右键均未验收。

## 系统读取路径核对

macOS 26.5，构建号 `25F71`，arm64e。本机只发现当前用户的图形会话：普通账户中只有本用户的 `gui/<uid>` 域存在，控制台登录记录一条。常见虚拟机登记目录、应用、命令行及运行进程未发现可用的本机 macOS 快照客体。这不是对所有自定义目录的穷举。没有创建账户、安装客体或修改用户的系统偏好和最近记录，也没有再次以临时 HOME 代替系统隔离。

**静态证据：系统 Dock 的读取路径。** Dock 可执行文件 UUID 为 `5DF5CC12-1875-3DEA-9DF7-48A3F8BEF94D`。`DOCKRecentsController.setBundleID:` 将传入的应用标识交给异步代码（`0x100010B44–0x100010B70`）。该代码使用 `kLSSharedFileListApplicationRecentDocuments`，将这个标识作为第三个参数交给 `LSSharedFileListCreate`（`0x1000ACFA8–0x1000ACFB8`）。`dataSource:` 调用 `LSSharedFileListCopySnapshot`（`0x1000AD144`）。条目读取及打开代码使用书签数据，而不是只凭显示名称（`0x1000AD720`、`0x1000AE584`）。这是对本系统构建中相关类的核对，不是一次在 VS Code 图标上触发的调用追踪，也不证明访问失败和真正清空可以只靠快照区分。

**另一条候选：LaunchServices 的最近项目接口。** 系统框架 UUID 为 `F32798D4-CA63-3935-B694-F45DAFFE5655`。实现中的 `_LSCopyRecentItems` 和 `_LSGetRecentItemCount` 都调用同一个按列表种类取数的内部函数 `_LSGetRecentItemsSharedLists`（`0x180CC66A0`、`0x180AC7AB0`）。该函数首次创建列表时，给 `LSSharedFileListCreate` 的第三个参数是空值（`0x180AC7B98–0x180AC7BA4`），不同于 Dock 传入应用标识。换用这个接口并没有得到一份独立的、专属于正式版 VS Code 的允许显示清单。没有调用这些未公开接口读取个人项目。Spotlight 的 `kMDItemLastUsedDate` 也只说明某文件上次使用的时间；它不证明该项目此刻仍在指定应用的系统菜单中。

可用本机 Xcode 工具重查；地址只适用于以上两个 UUID：

```sh
dock=/System/Library/CoreServices/Dock.app/Contents/MacOS/Dock
lsfw=/System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/LaunchServices.framework/Versions/A/LaunchServices
dyld_info -arch arm64e -uuid "$dock" "$lsfw"
dyld_info -arch arm64e -disassemble "$dock" | grep -Ei '0x100010B(44|48|64|70) |0x1000ACF(A8|B0|B8) |0x1000AD(144|720) |0x1000AE584 '
dyld_info -arch arm64e -disassemble "$lsfw" | grep -Ei '0x180CC66A0 |0x180AC7AB0 |0x180AC7B(98|9C|A0|A4) '
```

**运行证据：只验证了书签身份，不验证菜单成员资格。** [合成书签检查](debug/resolve-synthetic-bookmarks.swift) 在私有临时目录中创建两个同名文件夹和一个保存的双根工作区。运行 `swift .scratch/vscode-recent-projects/debug/resolve-synthetic-bookmarks.swift`；用 Foundation 的“不显示 UI、不挂载卷”选项解析，3/3 返回各自的完整路径，均非过期书签。此程序不登记或读取任何系统或 VS Code 历史。

**仍缺的证据：** 在独立 macOS 图形用户或可回滚客体中，将合成目标登记给正式版 VS Code，对照非空、系统清空、关闭和重新启用后哪些完整目标**当前允许显示**。在此之前不插入副屏右键项目组，不以旧缓存、相同名字或 VS Code 自身历史填补。从副屏选中后实际打开的目录或工作区也尚未验收。
