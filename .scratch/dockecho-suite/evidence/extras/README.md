# 11 · 小工具接入与验收

默认不显示入口，也不增加程序坞副本的图标或宽度。启用后，右键点按副本的访达，选择“小工具…”。面板按开关组合显示，全部关闭时提示去设置选择。关掉总开关会收起面板，保留各项偏好。

## 集成时接这两处

1. 在主设置侧栏增加“小工具”页。将 `ToolSettingsPage()` 放入现有的滚动详情页，由宿主提供标题、外边距和滚动。它复用 `SettingsGroup`、`SettingsToggle`。本工作树的 `25a1ed6` 与 `132a42b` 补丁相同，已有后者时不要重复引入。
2. 创建菜单栏菜单时，若 `ToolPanel.shared.isEnabled` 为真，加入 `ToolLayout.menuTitle`，在主线程调用 `ToolPanel.shared.show(on: screen)`。不指定屏幕时选指针所在屏幕，再回退到主屏。刷新菜单时重读开关；旧菜单项即使被调用也会再次检查。副本访达已在 `IconsView` 接入，勿再加一个图标。

主设置侧栏和菜单栏尚未接线。这一分支没有另造设置窗口，也没有默认启用面板。

## 偏好和行为

键与默认值集中在 `Sources/DockEcho/Constants/ToolConstants.swift`，使用应用自身的 UserDefaults。

| 键 | 默认值 | 行为 |
| --- | --- | --- |
| `toolsEnabled` | 关 | 控制入口与面板生命周期，关闭时卸载内容 |
| `toolsClock` | 开 | 面板打开时按本机日期、时区和时间格式显示 |
| `toolsClockSeconds` | 关 | 时钟开启时，按分钟或秒更新。关闭时钟后保留秒数偏好 |
| `toolsWeather` | 关 | 仅在手动提交城市时查询，不保存城市或气象结果 |
| `toolsMusic` | 关 | 只在点按播放、暂停、上一首或下一首时控制已运行的系统“音乐” |
| `toolsLauncher` | 关 | 显示应用启动器。隐藏时保留已固定应用 |
| `toolsPinnedApplications` | 空 Data | 最多 9 项，按选择顺序保存路径、包标识、可执行文件名和文件编号 |

时钟使用系统格式。面板不做位移或缩放动画，使用语义色和不透明底色。窗口限制在可用屏幕范围内，内容过高时垂直滚动。可按 Esc 收起。

### 天气

输入、启用、打开和重开面板都不触发天气请求。按回车或点“查询”后，DockEcho 将城市名交给 [Open-Meteo 地名检索](https://open-meteo.com/en/docs/geocoding-api)，最多返回 8 项，地名来自 [GeoNames](https://www.geonames.org/)。有多个候选时，先对照行政区、国家和坐标选择。单个结果或选定候选后，只用该城市的坐标请求 [Open-Meteo 天气](https://open-meteo.com/en/docs)，显示摄氏温度、体感温度和天气状况。无设备定位、无自动刷新、无自动重试。改字、取消或关闭天气会取消任务，过期响应不能覆盖新结果。离线时联网后手动重查。

使用公开的非商业端点，界面保留来源链接。商业分发前须复核 [Open-Meteo 条款](https://open-meteo.com/en/terms) 和服务方案。

### 音乐与打包

`build.sh` 在 Info.plist 加入 [NSAppleEventsUsageDescription](https://developer.apple.com/documentation/bundleresources/information-property-list/nsappleeventsusagedescription)：

> 仅在你点按小工具的音乐控制时，DockEcho 才会请求系统“音乐”播放、暂停或切换曲目。

只向标识为 `com.apple.Music`、路径为 `/System/Applications/Music.app` 的运行中进程发送无参数事件。四种事件分别为 `hookPlay`、`hookPaus`、`hookPrev`、`hookNext`。不轮询、不自动启动、不执行脚本。若被拒绝，在“系统设置 → 隐私与安全性 → 自动化”中允许 DockEcho 控制“音乐”，再按一次。macOS 12 对应“系统偏好设置 → 安全性与隐私 → 隐私 → 自动化”。超时先核对播放状态，不自动补发。

未更改签名方式、版本号或部署目标。若集成时改用强化运行时，需另核对 Apple Events 权利及最终签名；本轮没有签名或授权验收。

### 应用启动器

在设置或面板点“添加应用…”选择 .app，在设置中移除。点应用或在面板按 ⌘1 至 ⌘9 打开。只用所选安装路径，禁止 Launch Services 改用正在运行的其他副本。打开前再检查固定记录、实际路径、包标识、程序文件及文件编号，完成后比对回传的路径和标识。应用迁移或更新替换了程序文件时，移除后重新选择。此核对用于阻止误开副本，不是代码签名鉴定。

## 离屏验收

在本机 macOS 26.5、arm64 上使用独立偏好域、合成屏幕、空文件模拟的应用包和无副作用接收器。运行：

```sh
swift test -j 3 --filter 'Tool(Interface|Launcher|Music|Panel|Weather)Tests|SettingsComponentsTests'
swift test -c release -j 3 --filter 'Tool(Interface|Launcher|Music|Panel|Weather)Tests|SettingsComponentsTests'
```

- 已验副本访达默认隐藏、启用后从菜单动作进入、禁用后卸载，副本长度不变。六个开关均可取得焦点，焦点链与显示顺序一致。设置重开保留状态；固定时间验证跨日、时区、12/24 小时和秒数。
- 天气用受控响应覆盖未提交零请求、重名待选、选中坐标、单一命中、离线、无结果、错误与畸形响应、取消及迟到响应。
- 音乐接收器检查事件类、事件 ID、目标 PID 和无参数；模拟拒绝、待授权、重试和超时。应用接收器检查选择后的 URL、禁用副本替换、失效与回传目标不符。离屏窗口分派 ⌘2 仅命中第二个合成应用。
- `bash -n build.sh` 及提取的 Info.plist 语法、用途说明和最低系统版本已检查。Release 程序的 `LC_BUILD_VERSION` 为 macOS 12.3。未运行安装脚本。
- 没有把窗口置前，也没有发系统输入。离屏检查不代表真实 Tab 遍历、VoiceOver、系统选择器、真实应用启动、Music 播放与授权、线上天气、物理多屏或 macOS 12.3 真机已通过。这些留待集成后在获准环境验证。

### 截图

测试重新运行时图片写入 `.build/dockecho-tools/`。以下为留存的离屏内容区；设置开关因窗口未激活而呈灰色，开关状态另有控件回读。面板的“画板”和“笔记”为合成样例。

- 面板：[浅色](panel-light.png) · [深色](panel-dark.png)
- 设置：[浅色](settings-light.png) · [深色](settings-dark.png)
- 316 × 290 pt 模拟可用区域：[顶部](compact-top.png) · [滚动到底部](compact-bottom.png)
