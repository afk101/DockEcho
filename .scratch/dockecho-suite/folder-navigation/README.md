# 第 11 项 · 在文件夹快览里逐层浏览

[中文用法](../../../docs/settings.md#在文件夹快览里逐层浏览) · [复查脚本](check.sh) · [本机结果及图片校验值](evidence/verification.log)

在 **文件与暂存** 打开 **悬停时浏览文件夹**，再打开 **文件列表 → 在列表中浏览子文件夹**。默认沿用单层列表。点文件夹右边的 **›** 进入；点名称仍打开原件。左上角的 **‹** 带你回到原位置，**«** 直接回到起始文件夹。标题提示保留完整路径。点键盘按钮后，列表里 → 进入、← 返回；预览图片或 PDF 时左右键只交给文件预览，按空格或 Esc 回列表。

## 实际画面

| 场景 | 浅色 | 紧凑深色 |
| --- | --- | --- |
| 在「文件与暂存」打开独立开关，空格预览仍关 | [800 × 560](evidence/settings-light.png) | [680 × 420](evidence/settings-dark.png) |
| 从「春季特刊」进入「03 设计交付」，再进入「06 印前校对…」 | [332 × 314](evidence/child-light.png) | [254 × 314](evidence/child-dark.png) |
| 按 ← 返回「03 设计交付」，第 6 行仍选中 | [332 × 314](evidence/restored-light.png) | [254 × 314](evidence/restored-dark.png) |

[实绘测试](../../../Tests/DockEchoTests/FolderNavigationEvidenceTests.swift)使用隔离的设置窗口和实际 AppKit 浮层。图片来自隐藏视图的 `cacheDisplay`，不截桌面。窗口未激活，开关呈灰色；紧凑设置页已向下滚动到新开关。长标题和名称中间截短。另在 176 × 98 点的最小列表检查按钮命中区域、文字避让和辅助名称。沿用系统颜色和降低透明度处理；切换层级不用动画。进入较短的列表时保留本次浮层已有的可见行空间，避免指针落到面板外。

## 文件与操作验收

- [三级样本](../../../Tests/DockEchoTests/FolderNavigationWorkflowTests.swift)：在工作树的临时目录生成 3 个目录、48 个文本文件、1 张 PNG 和 1 份两页 PDF。普通底边、紧凑侧边两种布局都通过现有键盘按钮和窗口内 `sendEvent` 操作。前两层各按 End 到第 25 行，按 → 两次进入第三层，核对列表只有正确的图片和 PDF。空格看图、↓ 切到 PDF、→ 到第 2 页、← 回第 1 页，再按 ← 仍在预览。空格退回列表，按两次 ←，逐次核对选中项 URL 和整个可见矩形与进入前完全一致。演示保护清空列表和焦点。
- **浏览造成的修改为 0**。每种布局完成后逐项比较这 53 个对象的路径、文件号、修改时间和状态变更时间（纳秒），并比较所有文件的字节。另在父子目录放入同名不同内容的文本文件。回车、⌘ 回车和鼠标拖出分别送到隔离的打开、定位、拖动接收端，三者都指向子目录原件。拖出只声明 `public.file-url` 和复制，前后两份文件及目录均未改变。样本准备、权限与替换测试的安排、清理不计作浏览操作。
- [按需读取及取消](../../../Tests/DockEchoTests/FolderNavigationTests.swift)：悬停、选择、未取得焦点的 → 和再次悬停只列根一次。连续点两次进入、再点回到起点，后台列举顺序为根、子、孙、根。关闭新开关后，原单层列表不再调用导航读取器。把已读完的 A 层结果挂起，先返回再进入 B，最后释放 A，列表中只留 B 的同名文件。共检查 13 个分支，含暂停、演示保护、排除屏幕、换应用或目录、离开、两种开关重开、关闭、Esc、错层结果和根替换。
- [目录边界](../../../Tests/DockEchoTests/FolderLocationTests.swift)：全用自建样本，覆盖空目录、同名、长名称、移走、权限为 000、指向其他测试目录的链接与替身、应用包、根或中间层或叶目录替换。只替换祖先、保留后代文件号，也不能沿用原路线。空目录和无权限分别显示「没有可显示的项目」和「无法读取此文件夹」，仍可返回。显示隐藏项及三种排序与原单层读取对照。[选择恢复](../../../Tests/DockEchoTests/FolderNavigationViewTests.swift)另验重排后找回原项目、同名替换不继承选择。
- **设置重开**：一个 Release 测试进程在主设置侧栏选「文件与暂存」，用原生开关打开总开关和子目录浏览。另一个进程用同一临时偏好域重开，核对两者仍开，隐藏项、空格预览、暂存及复制仍关。关掉子目录浏览，重建偏好对象，确认总开关仍开。

## 复用与取消

1. [目录读取](../../../Sources/DockEcho/FolderLocation.swift)：仅用悬停的起点创建 `FolderLocation(root:)`。在后台任务里同步调用 `read(sortedBy:showHidden:previewFiles:)`，取得带有 `level` 的 `FolderListing`。只用本层的 `FolderLevel.child(_:)` 得到下一层，不接收拼接的任意路径。不开导航时仍走原单层加载器；导航模式不复用按路径缓存的旧列表。
2. 每次从根逐段开目录，按卷、文件号和创建时间核对身份。禁跟随链接；相对父目录句柄打开下一段，只用已核对的句柄列出一层。复用 [FolderLocalIO 和 FolderLocalFile](../../../Sources/DockEcho/FolderLocalFile.swift) 的本机卷、可用性和线程禁止下载策略。拒绝待下载、状态不明的 iCloud 项、不可读目录、别名、包和跨卷子项。没有递归索引或写回。打开、定位、拖出前用 `FolderLevel.available(_:)` 复核，再交给原有 URL 接收端。
3. [列表](../../../Sources/DockEcho/FolderPreviewTable.swift)用 `onNavigate` 发送 `FolderStep.child(URL)`、`.parent` 或 `.root`。[控制器](../../../Sources/DockEcho/FolderPreviewController.swift)只为返回保留路线、进入项身份和滚动原点，回来时重读该层，用 `restore(_:origin:)` 恢复。单次无修饰左右键只在列表主动取得第一响应者且面板为键窗时切层。没有新增全局监听。
4. 切层先清空旧行并保留返回操作。控制器递增请求代次、取消前次目录任务和文件解码，`request(_:restoring:)` 通过可替换的 `ReadLevel` 在后台读取。结果送回前用 `FolderLocation.accepts(_:)` 再验实际路线和身份，主线程核对代次、开关、指针和隐私。再次按下鼠标或换表也会使待执行的旧命令失效。收起时统一走 `hideNow()`，丢弃路径栈、列表、焦点和预览。可见时约每 0.5 秒复核当前路线，不重新列目录。已开始的系统调用不能强行中断。

## 检查记录和限制

基线 `2649f5b87a24fc0f974e44e3c2334b7207dba558`。本地提交：`9efc5df` 目录、`3b6a582` 列表、`c6af327` 控制器与开关、`5b74794` 实绘与复验。各步检查暂存差异后单独提交。未替换安装版、改系统 Dock、推送或发布。

首次设置回归在旧页面只找到 3 个开关，接入后为 4 个。另一次测试发现，目录读完后才替换测试根，之前已经读入内存的列表仍可能显示。加入返回前的身份复核后，同一延迟测试不再显示旧行。首轮测试还把预期抛错包进了 `XCTUnwrap`，并假定中英文名称的固定排序；改为先传递读取错误，再检查非空结果，按实际 URL 找行或使用明确的 A/Z 样本，保留拒绝和排序断言。

2026-12-13 03:33–03:35（北京时间），macOS 26.5 arm64、Swift 6.3。文件夹、预览、隐私、演示、暂存、设置导航和布局等相关回归，Debug、Release 各 **83/83**。另起进程写入与重开各 **1/1**。Release 构建通过，Mach-O 标注最低 macOS 12.3。在工作树根目录执行：

```sh
bash .scratch/dockecho-suite/folder-navigation/check.sh
```

日志和实绘生成在 `.build/folder-navigation-7658214346/`。脚本隔离偏好目录和临时目录，不启动安装版。为保留用户前台，替代上屏与外部操作回调，模拟指针和键窗判断，不向系统投键。没有实测 12.3 系统、物理双屏、前台焦点切换、VoiceOver 朗读、访达交接、跨应用拖放、网络挂载或第三方云占位文件。离线边界验证了状态判定和禁止下载策略，不能据此保证第三方提供者不自行同步。目录复核不是瞬时监控；系统接收 URL 后的行为不在浮层控制内。

交互参考 [DockFix 的子文件夹浏览](https://www.dockfix.app/changelog)、[Emil Design Engineering](https://github.com/emilkowalski/skills/blob/main/skills/emil-design-eng/SKILL.md) 与 [Apple Design](https://github.com/emilkowalski/skills/blob/main/skills/apple-design/SKILL.md)，采用原生按钮、即时反馈和可中断的返回操作。核对 [参考仓库许可（MIT，© 2026 Emil Kowalski）](https://github.com/emilkowalski/skills/blob/main/LICENSE)和[本项目许可（MIT，© 2026 Daniel Glazman）](../../../LICENSE.md)。未复制外部代码或资产，未新增依赖。
