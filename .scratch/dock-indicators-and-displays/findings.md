# 退出指示点与双屏 Dock 覆盖

## 验收标准

- 有白点的应用完全退出，或切为只在后台运行后，同一个固定图标仍可见，白点自动消失。用真实启动、切后台、退出和可见状态验证。
- 开启 `Also Show on the Display with the Real Dock` 后，两块屏幕都显示 DockEcho。系统 Dock 在两屏间移动时，其所在屏仍应遮住系统 Dock。用实际窗口、显示器归属和原生 Dock 位置验证。

## 初始证据

- 图 1 是用户报告的退出后仍有白点。图 2 中有系统样式的黑点和置底玻璃背景。先核对窗口所属进程，不能仅凭截图认定同一根因。
- 诊断开始时工作树在 `e674b75`，起始干净。运行中的安装包路径为 `/Applications/DockEcho.app`。当前设备 macOS 26.5，内屏和 HDMI 外屏都在线，非镜像。`includePrimaryScreen=1`。安装包与工作树暂未做二进制交叉确认。

## 本机复现

- 安装进程 31159。AX 读取到原生 Dock 位于显示器 1，矩形为 `(339, 1039, 1050, 68)`。该显示器实际倍率 2×，系统 Dock 在底部且常显。WindowServer 只列出显示器 3 的 DockEcho 窗口，层 21，矩形 `(2063, 942, 1249, 134)`。用当时的实际输入调用工作树覆盖区域构造器，2× 返回空，只将倍率输入换成 1× 即成功。覆盖层未显示时，目标屏过滤器略过系统 Dock 所在屏。对应 `DockCoverRegion.init` 与 `DockController.targetScreens`。
- 用真实 `DockController.start()` 与正常的 AppKit 启动/退出路径运行临时应用。退出前进程存在且有一个可见的 running 指示层；收到退出通知时进程已消失，AppKit 列表已移除它，复制 Dock 也已移除其图标。之后 +50 ms、+250 ms、+1.2 s 均无指示点。这个样本不是固定图标，没有复现用户照片中的遗留指示点。
- Apple macOS 26.4 SDK `NSRunningApplication.h` 及 AppKit 官方文档明确说明 `NSWorkspace.runningApplications` 随主事件循环更新，可对实际列表变化使用 KVO。DockEcho 当前在启动/退出通知里同步读取列表，周期检查只在 Dock 偏好或废纸篓变化时重建应用状态。该机制需要结合真实复现判断是否造成图 1。
- 读取过程中同一路径从 detached `e674b75` 变为 `fix-bug`。SwiftPM 在当前目录编译并通过 10 项既有测试。覆盖代码和监控路径的最终对照以当前 checkout 为准。

## 图 1 的根因与对照

- 图标匹配到固定项豆包浏览器（`com.bot.pc.doubao.browser`）。系统 `runningboardd` 日志显示，2026-12-10 15:31:48（本地时间）LaunchServices 用 `uielement:12448` 接管了同一个进程；图 1 附件写入时间为 15:32:21。该进程自 10:04:08 一直存在。后续实查仍无浏览器 AX 窗口、不是 `.regular`，系统 Dock 的该图标曾返回 `AXIsApplicationRunning=0`。从安装版 DockEcho 窗口单独取样时，豆包浏览器白点也已消失。无法回放截图当时程序接收过的全部通知。
- 独立临时应用复现同一种状态变化。DockEcho 的真实控制器先看到 AppKit 把它列为普通应用（role 0），并渲染白点。AppKit 把同一个活进程改为后台应用（role 1）后，+50 ms、+250 ms、+1.2 s 白点仍可见，且未收到退出通知。只调用同一个控制器的 `refreshItems()` 后，白点立即消失。真正退出进程的对照则在退出通知时就清掉白点。
- 调用顺序为应用向 macOS/AppKit 改变激活策略，接着 DockEcho 在 `DockModel.items` 读取 AppKit 的 `NSWorkspace.runningApplications` 并按 `.regular` 过滤，最后 `IconsView` 根据已保存的 `isRunning` 画点。缺失的一步在 `DockController`。它监听启动和退出，却没有在普通应用退到后台、进程继续存活时重读这个状态。周期处理 Dock 偏好时也会跳过没有偏好变更的情况，所以遇到其他刷新之前会显示旧点。临时应用没有固定到系统 Dock，仅验证同一可见点滞留的机制。
- 最小修复建议是在已有的一秒检查中比较普通应用清单，变化时复用现有刷新入口。验收需复用真实后台化路径，再检查豆包浏览器固定图标由有点到无点，以及普通进程退出的对照。

## 图 2 的根因与修复建议

- 用户启用同屏设置后，DockEcho 通过 macOS Accessibility 读取原生 Dock 的位置。覆盖区域会先检查屏幕倍率。2× 内屏在该步骤被拒绝，程序没有向 macOS ScreenCaptureKit 请求这块覆底画面。DockEcho 只在覆盖层就绪后给原生 Dock 所在屏创建副本，于是保留主屏原生 Dock，外屏仍正常显示副本。安装版进程实测证实该窗口分布，当前源码用实时数据对照证实唯一改变倍率即可通过构造。安装版未逐字节核验提交身份。
- 最小修复建议是支持当前双屏的 1×/2× 挡位，与屏幕相关的裁剪和 AppKit 窗口坐标沿用逻辑点，ScreenCaptureKit 输出尺寸按倍率转成像素，同时测覆盖层是否实际就绪。保留已有几何和覆盖失败回退策略。验收要把系统 Dock 分别移到当前 2× 内屏和 1× 外屏，观察各屏镜像、副本点击和覆盖结果。
- Apple SDK 和官方文档：`NSWorkspace.runningApplications` 是随主事件循环更新的列表；`SCContentFilter.pointPixelScale` 表示屏幕点到像素的转换倍率，`SCStreamConfiguration.sourceRect` 和 `width/height` 分别指定采样区域和输出大小。

## 可重跑验证

```sh
D=.scratch/dock-indicators-and-displays
"$D/debug/run.sh" display
"$D/debug/run.sh" demote
"$D/debug/run.sh" exit
```

两项失败场景退出 1。真实退出对照退出 0。条件不满足时退出 2，例如当前无系统 Dock 或测试图标启动后未出现。探针只观察安装版的窗口范围，并用工作树源码创建独立测试控制器和临时应用。测试不切换显示器、写入系统 Dock 偏好或重启安装版。测试脚本只清理从本次临时目录启动的测试应用。安装版单窗口截图、辅助图标匹配和系统日志只用于本地核对，无原始图像或日志入库。

## 修复确认及白点验收

用户已确认两项修复方案。白点修复复用 DockController 的每秒检查。应用变更激活策略时，从同一份普通应用清单判断变化并重建显示；已有启动和退出通知仍会立即刷新。Dock 偏好与废纸篓同时变化时只重新布局一次。

- 修前 `demote` 退出 1，后台化后 +1.2 s 的渲染层仍显示点。修后原命令退出 0，同一时刻点已自动消失，进程仍在。独立的 `exit` 对照退出 0，进程完全退出时点立刻清除。
- 用同一套真实控制器和 AppKit 应用生命周期验证。测试应用未固定，未重启用户的豆包浏览器。已有 10 项 SwiftPM 测试全部通过。
