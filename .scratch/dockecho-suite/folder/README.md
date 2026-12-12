# 固定文件夹悬停浏览 · 副本接入说明

只作用于 DockEcho 副本。默认关闭；启用后，悬停显示一层文件，单击副本图标仍走原有的 `DockActions.activate`，不是把单击改成展开。单击行打开，点放大镜在访达中显示。点标题栏键盘按钮后可用上下、翻页、Home/End、回车、⌘ 回车及 Esc；悬停本身不抢键盘。

## 接入中文设置页

将 `AppDelegate` 已持有的 `folderPreviews.preferences` 传给主窗口，在滚动详情栏挂载 `FolderPreviewSettingsPage(preferences: folderPreviews.preferences)`。共用 `132a42b` 的控件，页标题和外层滚动由宿主负责。**不要再创建第二份偏好模型**。同一实例写入 UserDefaults 并调用控制器的 `onChange`，立即收起旧面板、取消延迟与读取，下次悬停用新选项。本次没有新增侧栏入口。

| 键（见 `Sources/DockEcho/Constants/FolderPreview.swift`） | 默认 | 取值 |
| --- | --- | --- |
| `showFolderPreviews` | `false` | 悬停开关，与窗口预览开关独立 |
| `folderPreviewDelay` | `0.3` 秒 | 0、0.15、0.3、0.5、0.8、1 秒 |
| `folderPreviewSort` | `added` | 添加日期 `added`、修改日期 `modified`、自然名称 `name` |
| `folderPreviewShowHidden` | `false` | 是否列出隐藏项 |

下载及其他目录默认按添加日期倒序，缺失时依次用创建、修改时间。按修改日期时缺失则用创建时间；时间全部未知放最后，同时间按自然名称排序。`FolderListingLoader` 在后台读单层目录、核对可读性和目录修改时间、查缓存，按排序和隐藏选项区分。缓存最多 4 个目录、1 秒，超过 2,000 项不缓存但仍能滚到末尾。固定文档或包不弹出，不可读与空目录有不同提示。

## 面板与较新窗口预览 `bd9b9aa` 合并点

1. `Sources/DockEcho/DockController.swift` 的 `DockWindow.reportHover` 保留屏幕、方向、`anchor` 和 `hitArea`。副本固定项发 `.folder(item.url, target)`；系统 `RealDockWatcher` 不发此事件，不改它的 AX 检测。
2. 在较新 `PreviewController.swift` 的 `DockHover` 枚举中保留 `case folder(URL, HoverTarget)`。在 `PreviewController.hover(_:)` 的 switch 把 `.folder` 和 `.other` 合并为 `hideNow(); return`。保留新版的初始化、偏好、菜单跟踪判断、取消缩放/捕获及代次检查，勿用本分支旧控制器整份覆盖。若窗口菜单在跟踪，应暂缓文件夹呈现，菜单结束后重新确认指针，避免叠层。这一点须在合并后联验。
3. `AppDelegate.routeHover(_:)` 将同一事件分给 `previews.hover` 和 `folderPreviews.hover`，不要用任一方的开关短路另一方。`onIconClick` 同时调用双方 `hideNow()`。应用或其他图标使文件夹立即失效；`.away` 在显示前取消，显示后允许指针移入面板，离开跟踪区域 0.25 秒收起。切换、禁用和离开会使旧回调失效。
4. 共用 `DockPopoverPanel` 和 `applyDockPopoverCorners()`。按所在屏幕可见区域与底/左/右边缘定位，最多显示 11 行，放不下一行不弹出。行操作异步复核 URL，文件失效时拒绝。拖出仅报 `public.file-url`，源操作掩码仅 `.copy`，结束时收起，不执行移动或删除。

## 本机隔离验收

在仓库根运行；不会启动 DockEcho 主程序。测试使用独立临时目录和偏好域。`CustomLimitWindowTests` 会激活窗口，故本轮跳过。

```sh
mkdir -p .build/folder-tmp
TMPDIR="$PWD/.build/folder-tmp/" swift test -j 4 --skip CustomLimitWindowTests
swift build -c release -j 4
xcrun vtool -show-build .build/release/DockEcho
bash .scratch/dockecho-suite/folder/check.sh
```

本轮 36/36 通过，其中 11 项文件夹用例；原 `PreviewPanelTests`、`PreviewSwitchTests` 未改且通过。Release 可执行文件 `minos 12.3`，不等于已在 12.3 真机运行。

- 真实临时目录核对乱序、默认最新优先、自然名称、隐藏项、单层、空列表、无效路径、缓存更新；缺失日期和无权限回调通过可控输入验证。控制回调顺序，确认 A→B 逆序返回、切应用、离开、关闭均不恢复旧内容。
- 三边离屏副本使用 `NSEvent` 悬停；紧凑面板用键盘和滚轮分别到第 200 行，长名保留扩展名和完整路径提示。点击、按钮和回车操作由无副作用接收器核对完整 URL，滚到底后仍指向正确的同名项。文件改名后拒绝旧点击和旧拖出。
- 在原生拖动会话开始前取出 `NSDraggingItem`，独立粘贴板只读到一个文件 URL；隔离接收端复制后核对副本、原件、另一同名项字节。未连接真实接收应用。
- 离屏点按两个原生开关、选择两个菜单，重建偏好实例和设置宿主后仍为启用、0.5 秒、修改日期、显示隐藏项；再次关闭后重读为关闭。

### 实绘截图

脚本用 18 个合成项目、真实 `FolderPreviewPanel` 与 `NSHostingView`，按 Aqua/Dark Aqua 调用 `cacheDisplay`，窗口未上屏。重跑图片在 `.build/folder-check/evidence/`。离屏材质不代表真实桌面透色。

| 场景 | 浅色 | 深色（窄） |
| --- | --- | --- |
| 设置 | [520 点](evidence/settings-light.png) | [380 点](evidence/settings-dark.png) |
| 列表首屏 | [332 点](evidence/list-light.png) | [272 点](evidence/list-dark.png) |
| End 到第 18 行 | [末行](evidence/last-light.png) | [末行](evidence/last-dark.png) |
| 状态 | [空目录](evidence/empty-light.png) | [不可读取](evidence/unreadable-dark.png) |

**后续联验**：在允许占用前台的隔离会话中，用合成文件检查普通单击打开访达、真实默认应用与访达选中、键盘焦点交还、跨应用拖放与取消、真实材质和权限拒绝。合并后另验设置主窗口、窗口菜单/缩放互斥、隐私联动、真实双屏及 macOS 12.3。未操作日常文件，未推送、安装或发布。
