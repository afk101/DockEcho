# 12 · DockEcho 统一版接线和复验

2026-12-12，北京时间。工作树 `/Users/qihoo/.codex/worktrees/dcb9/DockEcho`，分支 `local/dcb9-suite-7648628352`，源码和测试截止 `dbaa559df402499aae70e92e283f4dcb18ff9617`。**本地候选**，未安装到 /Applications，未发布。文档提交只增加说明、验包脚本和离屏截图。此前 01–11 的分支记录（如“待接线”）是当时的状态；以本文和[中文使用指南](../../../docs/settings.md)为准。

## 一台 Mac 上能确认到哪一步

macOS 26.5（25F71），Apple Silicon，Swift 6.3，SDK 26.4。一块 1920 × 1080 点物理屏。所列测试数有重叠，不能相加。

- **完整 `swift test -j 4`：163/163，零失败、零跳过。** 17:21:41 起独立执行，启动时 HID 连续空闲 64 秒。17:21:50.753–17:21:51.155 经真实 `NSMenuItem` 两次进入“DockEcho 设置…”；仅前置自己的测试窗，实际校验尺寸变化、自定义数量、非法输入回退、关闭再开与切页保存。17:22:09 进程已退出。未发系统输入。
- Debug、Release 各 **162/162** 的离屏子集排除上面唯一主动前置的 `CustomLimitWindowTests`。十页都从正式侧栏切换，用原生开关、菜单项、选择器和录制按钮，切换到其他分类后取消录制；再用同名独立偏好域新建控制器和窗口，核对保存项。不是断电、登录或整机重启测试。
- 菜单、通知与指针屏幕：正式 `AppDelegate.startCommands` 接收注入注册器的回调；假指针屏 27、18、缺失及无效 ID 分支由快捷键测试覆盖。联合测试把当前一块屏的有效 ID 传入真实通知接收器，暂存面板只在离屏接收器中排版，校验落在该屏可用区；丢失 ID、屏幕断开或关闭功能，旧回调和菜单都不再打开。未发送系统按键。
- [旧入口编译核验](check-sources.sh) **9/9**，并对 .scratch 下的 shell 脚本执行 `bash -n`。无参数窗口预览和文件夹脚本各绘制 8 张样本到 `.build/{preview-check,folder-check}/evidence/`。浅深两种布局都在滚动文档中找到 30 项，滚到末项，Option 选择正确。文件夹用自建目录验证排序、末项、空目录和不可读状态。没有运行 `--live` 或操作已装应用的探针。
- `SIGN_IDENTITY=- ./scripts/package.sh` 生成工作树根目录 **DockEcho.app** 和 **dist/dockecho-aarch64-apple-darwin.tar.gz**。原工作树内的旧构建留在 `.build/dcb9-suite/pre-suite-DockEcho.app`。重新构建前，另存已有 DockEcho.app 和 dist；构建脚本会替换它们。
- [验包脚本](verify-package.sh) 校验 plist、`com.glazou.DockEcho`、1.2.2、`LSUIElement`、音乐 Apple Events 用途、可执行位和图标（512 × 512 icns，205035 字节）。Mach-O arm64 的 minos 与 plist 最低系统均为 12.3。原包和解压包都通过 `codesign --verify --deep --strict`，`diff -rq` 无差异。签名是 ad hoc，没有团队标识。没有启动正式包。

这次构建的 SHA-256（归档有时间戳，重建不保证字节相同）：

```text
7a955ee55b03faafaca8ba76dc79af8306120eb25858026bd3bbf84709ac9190  DockEcho.app/Contents/MacOS/DockEcho
8dd6aee7dcf7ee53e7fb5be38cae4624f53d8991c1af8e38a932f683378d38fe  DockEcho.app/Contents/Resources/DockEcho.icns
74a8ecc338f6c554ba03ee00f0ee4698d12aa5c09e6df421e46599b08e3c1fc5  dist/dockecho-aarch64-apple-darwin.tar.gz
```

## 页面入口与实绘

菜单栏 → **DockEcho 设置…**。每张都是该窗口内容区通过 AppKit `cacheDisplay` 直接绘制的首屏，不含系统窗口装饰。浅色用新域，深色用修改后重建的窗口；开关因未激活呈灰色，位置反映状态。较长页面向下滚动。隐私页使用标识为 SAMPLE 的示例屏幕，登录、更新、权限与快捷键用隔离服务，截图不表示用户实际状态。

| 分类 | 入口和行为 | 800 × 560 | 680 × 420 |
| --- | --- | --- | --- |
| 通用 | 四个开关与状态菜单双向同步 | [浅色](settings/01-light.png) | [深色](settings/01-dark.png) |
| 最近项目 | 旧预设、自定义输入、应用开关及固定项 | [浅色](settings/02-light.png) | [深色](settings/02-dark.png) |
| 应用快捷操作 | 右键扩展与浏览器资料分开控制 | [浅色](settings/03-light.png) | [深色](settings/03-dark.png) |
| 窗口预览 | 与通用共用开关；延迟、排序、布局、原屏优先 | [浅色](settings/04-light.png) | [深色](settings/04-dark.png) |
| 预览隐私 | 暂停、应用和显示器排除、镜像保护 | [浅色](settings/05-light.png) | [深色](settings/05-dark.png) |
| 显示器与外观 | 逐屏位置、大小及主题；隐藏副本仅本次 | [浅色](settings/06-light.png) | [深色](settings/06-dark.png) |
| 文件与暂存 | 应用拖放、共享列表和文件夹浏览 | [浅色](settings/07-light.png) | [深色](settings/07-dark.png) |
| 鼠标操作 | 八种手势；双击关时不延迟单击 | [浅色](settings/08-light.png) | [深色](settings/08-dark.png) |
| 系统与快捷键 | 登录、手动更新、两个按需注册的快捷键 | [浅色](settings/09-light.png) | [深色](settings/09-dark.png) |
| 小工具 | 菜单栏和副本访达右键，仅启用时出现 | [浅色](settings/10-light.png) | [深色](settings/10-dark.png) |

## 合并顺序、冲突与故障

起点为 detached `778330a`，图标 `b265bce`、组件 `132a42b` 已在历史中。先核对 4 个已暂存文件，没有未暂存差异或待解冲突。`MERGE_HEAD=f4182ed`，暂存与合并结果的 stable patch-id 都是 `0523bd756df16dc001e9b4a1ead383319b046902`。以此收尾并创建独立分支。其余树只读。以下记录前一阶段通过的功能组合，日志在本树 `.build/dcb9-suite/`。

| 本地提交 | 输入或接线 | 处理与阶段检查 |
| --- | --- | --- |
| d187efa | f4182ed | 原暂存窗口动作原样提交，9/9。 |
| 1c7a3b0 | 509bef1 | 双栏宿主与旧最近项目输入，6/6。 |
| 1675df7 | 8b78cbd，含 9c54519、ec63209 | 鼠标手势、窗口与应用菜单，31/31。 |
| 58b4932 | 283fede，含 bd9b9aa | 侧栏底色与显示器后缀常量取并；预览开关、应用排除键都复用一份，42/42。 |
| eaaba53 | d419469 | 重配图标既更新外观又撤销旧手势。每屏偏好触发现有控制器重算副本、覆盖和避让，36/36。 |
| dafa051 / 7ff7480 | efe7b8b | 合并 `.folder` 与窗口路由，22/22。先重现暂停后仍排队、旧结果可能写回、既有列表未清空，再修复，组合 26/26。 |
| 5076fcb | 3d1b742 | 保留主设置布局；编译和旧测试分别暴露缺少 label 字体、minimumGroupWidth，补齐。应用、废纸篓、暂存各自分派。保留按下与松开身份检查、取消手势、拖入高亮、左下窗口数及右上通知；暂存显示独立计数。移植另树未提交的目录与文本混合批次测试，只做判定，未执行终端。29/29。 |
| 515bb32 | e40d734 | 应用项目菜单取代旧的 VS Code 单一路径，不重复插入最近项，35/35。 |
| e34edaf | b4593b0 | 快捷键与暂存共用一个开关，38/38。 |
| 92327df | a281dfd | 工具入口和项目、应用菜单并存，避免重新引入旧最近项函数。打包同时保留 icns 与音乐用途说明。30/30。 |
| 1d81700 / 13d0c42 / 85124e4 | 设置、菜单、运行联动 | 先验证只有两页，再装入十页，13/13。启动时先订阅再注册，结束时反注册；菜单组合 20/20。副本共用偏好域和暂存即时增减，组合 43/43。 |
| 279d333 / 880da83 | 设置重建与截图 | 离屏 source-list 选中行曾黑底黑字，改用 AppKit inset 普通高亮。测试宿主版本 16.0 曾误入页面，改为从应用包或未打包回退值统一取版本，6/6。 |
| 4a13b54 / 802a595 | 兼容与说明 | 递归收集 Swift 子目录、穷举 .folder、探针 State 改名避免遮蔽 SwiftUI、适配可取消截图及滚动视图。已装探针的截图 API 限 macOS 14+，可用性检查放在异步调用之前。注释随预览放置、布局、点击、缩略图和移除逻辑迁移，基线 284 条不同的独立源码注释均可找到。14/14 组合。 |
| dbaa559 | 统一入口测试 | 把设置重开改为直接调用 AppDelegate 的正式菜单项。抽取测试宿主后遗失 tools 变量，编译检查发现，改为同时返回原面板供断言。 |

`4dfc9a9`、`25a1ed6`、`132a42b` 的 stable patch-id 均为 `c7e0b719266f18abf49f5dd5946200b75858e7a2`。保留输入分支的祖先关系，只保留一套组件和一份行为。通用四键、应用排除、暂存、工具各一处字符串声明。应用只创建一套 DockController、PreviewController 及其 PreviewPrivacy。时钟、预览跟踪按面板生命周期启停；更新窗口数复用原有周期，未为每个设置页或显示器另起轮询。

窗口和文件夹共享暂停、目标屏和面板位置判定；应用排除仅作用于窗口。窗口菜单跟踪中暂缓文件夹，菜单关闭后重新检查指针。规则变化取消等待、读取、放大和截图任务，清空已展示内容；重查当前策略和代次后才允许交付。正在系统内同步执行的一次目录读取或截图不保证物理中断，迟到的结果会被丢弃。

## 复验（从工作树根目录执行）

```sh
# 不前置窗口
DOCKECHO_CAPTURE_SETTINGS=1 swift test -j 4 --skip CustomLimitWindowTests
swift test -c release -j 4 --skip CustomLimitWindowTests
bash .scratch/dockecho-suite/integration/check-sources.sh
bash .scratch/dockecho-suite/folder/check.sh
bash .scratch/dockecho-suite/preview/check.sh

# 仅在前台空闲时执行，真实菜单会前置本测试的设置窗口两次
swift test -j 4

# 已备份旧产物后执行；不带 --install。脚本只打本地 Apple Silicon 包。
swift build -c release -j 4
SIGN_IDENTITY=- ./scripts/package.sh
bash .scratch/dockecho-suite/integration/verify-package.sh
```

十页重绘输出在 `.build/dcb9-suite/settings/`。若只查入口，分别用 `swift test --filter SettingsSuiteTests`（离屏）和 `swift test --filter CustomLimitWindowTests`（会前置窗口）。实机签名、权限和启动状态不能由测试进程或验签结果推断。

## 第二轮从这里继续

1. **独立测试账户和可用前台**：先确认没有其他 DockEcho 实例干扰，在明确允许的专用环境中冷启动这一包，核对菜单栏、设置开关落盘与退出重开。真实登录项、批准与撤销、全局热键实际注册/冲突和系统权限弹窗本轮均未操作。不能用 ad hoc 验签代替正式签名、公证或权限延续性。
2. **两块物理屏**：当前只有几何、同名屏、断接、镜像和覆盖帧样本。用不同分辨率的屏幕切换系统程序坞，核对三边副本、热拔插、覆盖首帧与失效回退、实际窗口避让、跨屏移动、右上通知和左下窗口数。逐屏触发暂存键，关闭再按应无面板；拖入一个隔离文件，跨屏拖出核对副本与原件。未用真实访达拖放或清倒废纸篓。
3. **权限和真实应用边界**：在独立测试账户中逐项核实辅助功能拒绝、录屏缺失、列表回退、隐私切换与实际窗口动作。没有读取日常历史、操作真实浏览器资料、第三方应用、目录选择器、Docker 引擎或音乐，也未发起真实天气、更新请求。应用动作和文件交付以样本、替身与隔离接收器为限；实体鼠标、触控板、系统菜单焦点仍待验证。
4. **旧系统**：minos 与编译目标是 12.3，不代表已在 12.3 运行。另验 12.x 的登录项入口、旧抓图回退和历史文件格式，再验 13+ 实际登录状态与 14+ 截图。额外 onboarding 探索未纳入本轮。
