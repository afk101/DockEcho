# 显示器与外观：接入和复验

每台显示器可以单独决定是否显示副本、停靠在哪一边、是否自动隐藏和图标大小。主题、背景、圆角和窗口数字对所有副本生效。没有设置时沿用原有行为。DockEcho 不写系统程序坞偏好。

## 接入中文设置中心

在设置中心新增“显示器与外观”分类，在 `page(for:)` 的对应分支返回 `DisplaySettingsPage(controller: controller)`。传入应用已经启动的同一个 `DockController`，不要另建实例或重复调用 `start()`。页面复用 `132a42b` 的分组、行和开关。标题、边距和纵向滚动由宿主提供。此工作树未接入主设置容器。

“通用”页的 `includePrimaryScreen` 仍控制能否在系统程序坞所在屏幕显示副本。该项关闭、此屏副本关闭、全部暂时隐藏、原生几何不支持或覆底画面未就绪时，保留原生程序坞。同屏覆底范围按系统程序坞计算，副本的位置和避让按本屏设置计算。

## 保存与刷新

- `displaySettings.<屏幕 UUID>`：保存 `DisplayPreferences`。取不到 UUID 时退回显示器 ID。同名屏用编号和相对位置区分，名称和顺序不作存储键。默认 `isEnabled = true`；`orientation`、`autohide`、`tileSize` 留空即跟随系统。图标可设 16 至 128 点，空间不足时继续按原算法缩小。
- `dockAppearance`：保存 `DockAppearance`。默认跟随系统，保留原有背景材质和自动圆角，背景不透明度 100%，不显示窗口数。可以选浅色或深色，将不透明度调到 0% 至 100%，将圆角调到 0 至 36 点（不超过短边一半）。降低透明度时改用不透明背景；减少动态效果时不放大、不弹跳、不做自动隐藏渐变。不会改写保存值。
- 两个键都用同一 `UserDefaults` 域中的二进制属性列表。恢复默认会移除对应键，不动其他显示器。在主线程调用 `DisplayPreferences.save(for:defaults:)` 或 `DockAppearance.save(defaults:)` 保存；两者都发出 `DockEchoDisplaySettingsDidChange`，控制器立即重新计算副本。系统程序坞切屏和显示器重新配置仍走原来的窗口协调流程。
- 临时隐藏用 `controller.copiesHidden = true`，恢复用 `false`。该值只在本次运行有效。隐藏时撤销覆底请求、关闭副本并清空避让；恢复时按最新设置重建，同屏仍需等有效覆底。自动隐藏的副本不占用避让空间。
- 整合树新增每屏的 `runningItems`，旧配置默认镜像全部。只有存在副本且启用窗口数或至少一个副本选了本屏运行项时，控制器才在后台按秒查询 WindowServer，一次供全部副本使用。按普通应用的进程和包标识汇总当前桌面各屏的屏上窗口，限普通层级、非全透明、至少 60 × 40 点；不含最小化、隐藏或其他桌面的窗口。按窗口边界和显示器范围归屏，不使用窗口标题或缩略图，不申请新权限。左下黑底数字最多显示 99+，右上红色通知角标仍走原有辅助功能读取路径。见[分屏规则和实绘](running-apps/README.md)。

## 本机验证

2026-12-12，macOS 26.5，Swift 6.3。原暂存变更先验收 10/10，再提交。以下检查通过：

```sh
swift test --filter 'Display|DockAppearance|DockWindowCount|DockCover|DockBadge|CopyHoverSlot|SettingsComponents'  # 24/24
swift test --skip CustomLimitWindowTests  # 39/39，包含上面的 24 项
swift build -c release
xcrun vtool -show-build .build/release/DockEcho  # minos 12.3
DOCKECHO_DISPLAY_EVIDENCE=1 swift test --filter DisplayRenderingTests
```

- 隔离偏好：用未显示的 AppKit 面板驱动原生开关、分段控件和滑杆，关闭再新建页面，读回左侧、关闭自动隐藏、72 点、深色、75% 和 18 点。用两个还原按钮的同一绑定恢复，再次重开核对默认值和键移除。旧控件不能把已拔掉屏幕的值写到新屏。另验 431 点窄栏、长名称和无屏状态。
- 拓扑样本：两台同名显示器分别配置，断开、重排、接回后按身份恢复；三屏样本切换原生程序坞，校验禁用屏、过期 ID 和覆底未就绪的回退。
- 离屏运行：实际创建 `DockWindow`，校验左、右、底边及右侧唤起区，40 点图标的避让深度为 60.8 点。向控制器提供模拟原生边界和覆底首帧状态，检查隐藏、恢复、失帧、停用时的覆底请求和占位。首次直接读取尚未显示的根图层得到两张相同空图；改为先完成绘制、布局和图层提交，再检查最终像素、圆角、背景透明度和两种数字。
- [浅色设置](evidence/displays/settings-light.png) · [深色设置](evidence/displays/settings-dark.png) · [浅色副本](evidence/displays/copy-light.png) · [深色副本](evidence/displays/copy-dark.png)。图中为样本数据，浅色 80% / 14 点，深色 95% / 28 点。信息图标同时显示窗口数 3 和通知 42；邮件同时显示 99+ 和 1,234+。

当时仅一块物理屏（1920 × 1080 点），前台留给用户。未做真实双屏热插拔、移动系统程序坞、ScreenCaptureKit 覆底、实际窗口改尺寸、真实应用角标或鼠标点击按钮联验。跳过唯一会激活前台的旧设置窗口测试 `CustomLimitWindowTests`。仅验证部署目标，未在 macOS 12.3 实机运行。未安装、推送或发布。
