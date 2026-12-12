# 窗口预览隐私

## 设置接线

把 `AppDelegate` 持有的 `previews.privacy` 传给设置中心，在滚动的详情区嵌入 `PreviewPrivacySettingsPage(privacy: previews.privacy)`。不要另建 `PreviewController`，也不要把隐私开关写成原有“显示窗口预览”的反值。关闭隐私模式不会替用户开启原来关闭的功能。此分支没有改主设置导航。

`PreviewController` 已接入隐私规则。系统程序坞和副本的悬停先检查应用和目标屏，再在排队结束时复查。来源受限的窗口在统计和分组前移除，标题列表同样适用。显示前检查面板位置。缩略图和放大图在请求前、每个系统抓图调用前、结果交付时都复查；放大图还检查自身位置。已交给系统的单次抓图不能保证物理中止。更改任一隐私规则或显示器配置会立即清空整组预览、取消等待和在途任务，使旧结果失效。解除限制后重新悬停才会预览。

**文件夹预览已接入**：共享同一个 `privacy`。排队、读取、呈现和异步写回前重新调用 `privacy.policy().allowsPanel(on: ScreenGeometry.displayKey(screen), frame: rect)`，尚未布局时可省略 `frame`。不传应用 ID。订阅 `privacy.invalidated` 并保留订阅，收到后应取消排队与读取、废弃旧回调、关闭并清空内容。不能缓存上一轮的策略快照。

## 本机偏好

| UserDefaults 键 | 类型 / 默认 | 作用 |
| --- | --- | --- |
| `presentationProtection` | Bool / false | 手动演示保护，跨重启保留，不改写下列开关和名单 |
| `pausePreviewsForPrivacy` | Bool / false | 临时暂停全部预览，保留其他选择 |
| `hideMirroredPreviews` | Bool / false | 仅开启后查询 Core Graphics 的镜像组及硬件镜像组状态 |
| `excludedPreviewBundleIDs` | [String] / [] | 与应用快捷菜单 ec63209 共用的 Bundle ID 数组，修改前重读列表，不保存路径 |
| `excludedPreviewDisplayKeys` | [String] / [] | 复用 `ScreenGeometry.displayKey`，优先 UUID，取不到时用显示器 ID。编号和名称仅用于辨认 |
| `showWindowPreviews` | Bool / true | 原有窗口预览总开关，本页不改动 |

同名屏按稳定身份区分。断开后保留已停用的屏幕，可手动移除。手动停用和自动镜像限制取并集。启用屏幕限制时，窗口只要与受限屏有面积相交就不预览，无法确认来源的窗口也不预览。已有面板使用跟踪计时器每约 0.2 秒复核来源位置；无屏幕限制时不做这项轮询。规则变更不等轮询。列表类型异常时不覆盖原值，暂停显示。

**暂停预览不等于[演示保护](../presentation/README.md)。** 共享前可在菜单栏开启演示保护，一并收起暂存、项目、资料入口和副本角标。这两个开关都不控制系统或其他软件的共享内容。

## 验证及边界

仓库根目录运行 `bash .scratch/dockecho-suite/privacy/check.sh`。使用独立 UserDefaults 域、合成屏幕与窗口、无可执行文件的样本应用包。AppKit 只在隐藏视图上操作原生开关和按钮；选择器注入取消、无效文件和样本 .app 结果，没有弹出系统面板。

- [浅色 480 点](evidence/privacy-light.png) · [深色 340 点](evidence/privacy-dark.png) 均由隐藏视图缓存生成，不是屏幕截图。
- [验证日志](evidence/validation.log)：Debug 和 Release 仅运行脚本白名单，不启动应用。12 项新增测试包括规则 5、取消与失效 4、设置界面 3。其余 13 项验证既有分组、布局、面板、显示器和共用控件等。
- 取消、延迟放大和迟到结果使用生产代码中的 `PreviewWork`、无采屏能力的惰性任务、未派发的工作项及离屏内容视图检查。不是从真实鼠标事件发起截图的端到端测试。旧验收脚本只做类型检查，不运行。
- 待联验：主设置导航、系统应用选择器、快捷菜单真实联动、文件夹预览、实体多屏热插拔与镜像、前台悬停及系统截图授权/拒绝分支。未查询或更改权限，未安装、推送或发布。

### 本次核对（2026-12-12，北京时间）

初始 HEAD 为 `0c974e3`，保留并核对原来暂存的 `132a42b` 合并，2/2 后提交 `15a7ccd`；再合入 `bd9b9aa`，11/11 后提交 `220d3c9`。此时预览尚未读取快捷菜单的排除键，截图取消依赖面板收起。随后按规则 `db3bdb2`、运行拦截 `926f51d`、中文页 `7005306` 逐步提交。

开发时先解决两个编译命名冲突：SwiftPM 同名源文件改用 `PreviewPrivacyKeys.swift`，测试域名称改为 `suite`，避开 XCTest 的 `name`。隐藏视图里 SwiftUI 默认按钮未提供可检查的 NSButton，改用原生 NSButton 后，离屏验收实际调用了添加和移除。16:17:38 至 16:18:29 的最终复验，Debug、Release 各 25/25，Release 可执行文件的最低系统为 macOS 12.3。此项验证部署目标，不代表在 12.3 真机运行过。
