# 第 7 项 · 拖动悬停唤窗

[中文操作步骤](../../../docs/settings.md#拖着文件找到某一扇窗口) · [检查脚本](check.sh) · [Release 记录](evidence/verification.txt) · 基线 `dae4811a0eb8af8cdf27ebbe226a1cf7dd4a78a6`

**在列表里松手是取消，不是投递。** 开启「文件与暂存 → 拖动悬停唤窗」后，拖着文件先停在副本图标，再停在一行标题上。窗口到前面后仍要按住，移进该应用的文档或编辑区，确认它愿意接收再松手。只有原拖动会话仍在、目标应用也接受该操作时，macOS 才会把原拖动交给目标。应用可拒绝，也可能不允许切到前台。DockEcho 不重放手势，不转交文件，不调用打开、移动或恢复窗口的后备路径。

## 离屏实绘

| 场景 | 浅色 | 深色 |
| --- | --- | --- |
| 设置页 | [默认关闭，0.6 秒](evidence/settings-light.png) | [开启后重开，0.9 秒](evidence/settings-dark.png) |
| 两个同名草稿、长标题、无标题 | [等待选择](evidence/list-light.png) | [高亮第二行，位置在右侧](evidence/list-dark.png) |

[紧凑列表第 9 页](evidence/compact-last.png)显示第 17 个窗口。图由隐藏的原生设置页和选择区绘制，不是桌面截图。选择区不取键盘焦点，使用系统字号与语义色。小框只画相对位置，不抓窗口画面。移开立即撤掉高亮，不依赖动画；停留在箭头上翻页。

## 为什么悬停与投递分开

- 对照 [NSSpringLoadingDestination](https://developer.apple.com/documentation/appkit/nsspringloadingdestination) 后，使用已有的 [NSDraggingDestination](https://developer.apple.com/documentation/appkit/nsdraggingdestination) 回调。这里需要分别判断图标和标题两处停留，不把系统识别的一次弹开当成窗口选择。开关默认关，每次停留可选 0.4、0.6、0.9、1.2 秒。移动超过 5 点或换行重新计时。
- 只处理包含本地文件 URL 的拖动。复用本地卷检查，不据此推断文件内容、可读性或云端下载状态。不保留拖动对象或文件数据。用[系统序号](https://developer.apple.com/documentation/appkit/nsdragginginfo/draggingsequencenumber)、拖动粘贴板名称和变更计数核对同一手势。副本图标的悬停槽可以比实际放下的热区宽。直接在图标松手仍须独立打开「拖到应用图标打开」、原操作协商有效且放在原图标内；废纸篓和暂存各有独立规则。
- 选择区的 [draggingUpdated](<https://developer.apple.com/documentation/appkit/nsdraggingdestination/draggingupdated(_:)>) 和进入回调始终返回空操作，准备和执行投递都返回 false。两处都请求[周期更新](<https://developer.apple.com/documentation/appkit/nsdraggingdestination/wantsperiodicdraggingupdates()>)。离开图标跨到列表时最多保留画面 0.4 秒，尚未选中任何行；更新中断超过 0.5 秒就作废。若系统不给拒收区连续回调，或无法确认按键仍按下，就不唤窗。定时器只能取消，后台结果不能唤窗。
- 只用现有辅助功能权限，`AXIsProcessTrusted()` 不提示授权。按应用安装路径确定唯一运行实例，沿用预览隐私与显示器边界。先验证窗口角色、进程、位置和最小化状态，再读标题。只接受完全在本屏的窗口，不按同名、行号或“最前窗口”补选。停稳后重新读取成员，在下一次拖动回调复核原 AX 对象、位置、权限、按键和指针。清空选择后只对选中对象执行一次 `kAXRaiseAction`，成功才设置主窗口、焦点和应用前台属性。无延时二次唤起，不增加全局输入监听。
- 退出、松手、拖动结束、权限丢失、源副本移除、目标关闭或移动、隐私变化、切应用或桌面、屏幕变化、关闭开关和换拖动都会取消待办。没有收到退出事件时靠超时收起，不凭时间猜测松手。各应用报告 AX 窗口和处理前台请求的行为可能不同。

## 隔离验收与待验项

2026-12-13 北京时间，macOS 26.5 arm64、Swift 6.3。工作树根目录运行 `bash .scratch/dockecho-suite/drag-windows/check.sh`。定向 Release 测试 **93/93**，含新增窗口目录、列表与手势测试 11 项。Release 构建通过，`vtool` 核到二进制最低 macOS 12.3。输出在 `.build/drag-previews/`。

1. 临时文件、私有粘贴板、隐藏的副本和两个同名 AppKit 面板。用测试拖动对象经过实际图标热区和选择视图，用模拟目录与计数回调代替跨进程 AX。底、左、右三个方向都只选择第二个窗口，唤起请求计数均为 `[0, 1]`，重复更新不增加。打开回调为 0，原件字节、粘贴板变更计数和两个窗口的位置不变。没有向任何应用发送文件。
2. 快速经过、换行重计、首次无权限、在列表松手、过期读取、关闭或移动目标、隐私或显示器变化、关闭功能等均用隔离对象检查，不向真实窗口投递负例。另开原图标开关并在图标内明确放下时，测试打开回调恰好一次。回归覆盖原拖放、废纸篓协商、暂存、文件夹拖出、预览、显示器与设置重开；不执行真实回收。
3. 验证中修正了空间不足时视图初始化顺序、装入面板后内容尺寸被重置导致的裁切。侧边副本测试沿用受支持的底部系统 Dock 配置，单独指定副本朝向，不改系统位置。
4. **真实手势待验**：本单不占用用户前台。上述结果不能证明 WindowServer 持续转发拒收区事件、真实 AX 前置或跨进程交接。后续需有可用前台及明确授权，使用自建拖动源和双窗口接收应用、无害样本，确认原手势在选中窗前置后仍能进入接收区，且只在用户明确松手后接收一次。物理双屏与 macOS 12.3 实机亦待验。未替换安装版、推送或发布。

## 设计参考

[DockDoor File Tray](https://pro.dockdoor.net/features/#filetray)用于对照暂存和继续拖动的区别；本功能不暂存。参考 [Emil Design Engineering](https://github.com/emilkowalski/skills/blob/main/skills/emil-design-eng/SKILL.md) 和 [Apple Design](https://github.com/emilkowalski/skills/blob/main/skills/apple-design/SKILL.md) 的即时反馈、可中断操作和原生外观建议。没有复制第三方实现或资源，没有新增依赖，沿用[本项目许可](../../../LICENSE.md)。
