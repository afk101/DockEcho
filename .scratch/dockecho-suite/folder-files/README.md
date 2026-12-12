# 第 6 项 · 在文件夹列表里比较本地图片和 PDF

[中文操作步骤](../../../docs/settings.md#按空格预览文件) · [验证记录](evidence/verification.log) · 基线 `727de4f62870d19c313bd806a3e56dcac8bf0021`。仅限本地候选，未替换安装版、推送或发布。

## 实际画面

| 操作 | 浅色 | 紧凑深色 |
| --- | --- | --- |
| 开启「按空格预览文件」 | [520 × 363](evidence/settings-light.png) | [380 × 393](evidence/settings-dark.png) |
| 在 30 项中选中第 28 项 | [332 × 458](evidence/list-light.png) | [254 × 458](evidence/list-dark.png) |
| 空格：蓝色的「晨光」 | [520 × 458](evidence/a-light.png) | [254 × 458](evidence/a-dark.png) |
| ↓：橙色的「晚霞」，长文件名 | [520 × 458](evidence/b-light.png) | [254 × 458](evidence/b-dark.png) |
| ↓：绿色的「色彩校样」，PDF 1/2 | [520 × 458](evidence/pdf-light.png) | [254 × 458](evidence/pdf-dark.png) |

[检查程序](main.swift)只生成临时样本。图来自正式 AppKit 浮层和嵌入 `NSHostingView` 的设置页，使用 `cacheDisplay` 离屏实绘，不截桌面。窗口不激活，开关呈灰色，材质不含桌面背景。沿用系统字号、语义色、圆角和降低透明度处理；面板不做进出动画。标题从中间截短，提示保留全名，按钮有辅助功能名称，预览图包含文件名和 PDF 页码。

## 读什么，何时清除

- 总开关和独立开关都打开后，沿用原悬停延迟、排序和隐藏项设置。只列一层，不预取其他目录。后台列目录时只为候选项记下文件元数据，不读图片内容、PDF 或多行缩略图。短期目录缓存按预览开关分开；未启用时仍走原列表路径。
- 仅点了键盘按钮、面板为键窗、列表是第一响应者、已选行、未按住或拖动文件时，才用单次无修饰空格切换。不开全局监听。预览保留列表和键盘焦点，由独立滚动区处理缩放和滚动。原来的打开、访达定位、仅复制拖出不走预览解码器。
- 开启后只列本机目录，路径不能经过符号链接。先用 `getmntinfo_r_np(MNT_NOWAIT)` 排除已登记的远端与自动挂载路径。同步文件操作期间将线程的 `IOPOL_MATERIALIZE_DATALESS_FILES_OFF` 策略打开，退出还原；设置失败则拒读。禁跟随符号链接，拒绝别名、非普通文件、`SF_DATALESS` 和卷状态不明的文件。对 [iCloud 下载状态](https://developer.apple.com/documentation/foundation/urlresourcevalues/ubiquitousitemdownloadingstatus) 只接受已有本地副本的 `current` 或 `downloaded`，不要求它是云端最新版。没有调用下载或联网接口；无法保证第三方提供者不自行同步或始终正确报告驻留状态。
- 到空格或预览中的选择、页码变化才读所选文件。按暂存已有的设备号和文件号比对身份，再核对字节数和纳秒级状态变更时间。先用仅事件句柄验证，再以只读句柄读前、读后以及解码结束复核，不按名称重连。单文件最多 64 MiB，原图最多 1 亿像素，输出长边最多 2048 像素。不写回原件，不持久化预览或阅读记录。页码变化会重读这一个文件，不提前画下一页。
- 切换选项、翻页或退回列表先清图像、标题、提示和辅助标签。暂停、屏幕受限、切目录或应用、关闭开关、隐藏副本会收起浮层。失去键盘焦点关闭文件预览；指针移出图标和浮层的过渡区域后沿用 0.25 秒收起延迟。串行解码，取消排队任务，已开始的系统解码不能硬中断；回调复核版本、选择、隐私和焦点。显示期间约每 0.5 秒异步核对文件元数据，移走或替换后清空，非瞬时文件监控。目录短期缓存最多 1 秒；原地改写后可稍候重新悬停以取得新身份。

## 原生控件和出处

- 参考 [DockFix 的 Quick Look in Stacks](https://www.dockfix.app/changelog) 的空格与方向键，但不对指针下的任意文件响应。这里必须先主动取得列表焦点，沿用 [NSPanel 的按需键窗](https://developer.apple.com/documentation/appkit/nspanel/becomeskeyonlyifneeded)。
- 对照 [QLPreviewView](https://developer.apple.com/documentation/quicklookui/qlpreviewview) 后，选用 [NSImageView](https://developer.apple.com/documentation/appkit/nsimageview) 和 [NSScrollView](https://developer.apple.com/documentation/appkit/nsscrollview/allowsmagnification)。这样只交给视图已核验的像素，不把原始路径交给系统全局快览或扩展重新读取。图片由 [Image I/O](<https://developer.apple.com/documentation/imageio/cgimagesourcecreatethumbnailatindex(_:_:_:)>) 生成一张带方向变换的主图。PDF 用 [Quartz](https://developer.apple.com/library/archive/documentation/GraphicsImaging/Conceptual/drawingwithquartz2d/dq_pdf/dq_pdf.html) 从内存创建文档，按裁切框、旋转和目标尺寸[绘制当前页](<https://developer.apple.com/documentation/coregraphics/cgcontext/drawpdfpage(_:)>)，不执行链接、表单或脚本。PDFKit 只用来生成测试样本。系统解码器能否打开特定变种取决于本机系统。
- 设计参考 [Emil Design Engineering](https://github.com/emilkowalski/skills/blob/main/skills/emil-design-eng/SKILL.md) 和 [Apple Design](https://github.com/emilkowalski/skills/blob/main/skills/apple-design/SKILL.md) 的直接反馈、可中断操作和系统控件建议。该仓库为 [MIT，© 2026 Emil Kowalski](https://github.com/emilkowalski/skills/blob/main/LICENSE)。只参考交互，没有复制第三方实现或资产，没有新增依赖。本项目沿用 [MIT，© 2026 Daniel Glazman](../../../LICENSE.md)。

## 验收与边界

- 真实列表与临时文件：两种外观均从悬停开始，用实际键盘按钮和窗口内 `sendEvent` 选择第 28 行，空格打开，向下连切两次。核对选中 URL、标题和画面像素，再向右翻到第 2 页。空格后回到原框、相同滚动位置，第 30 行仍选中且表格仍为第一响应者。重新打开后分别模拟指针离开和隐私暂停，确认图像、名称和列表都清空。前后三个原件逐字节相同。
- 为不打断用户，进程禁止激活，替代上屏回调，只在检查程序内模拟键窗判断与指针坐标。悬停和退出时，[独立进程](Receiver.swift)各向自己的隐藏窗口发一个空格，四次均由其第一响应者收到，没有向系统投键。这不是物理键盘向日用应用投递的证明。未验证真实键窗切换、触控板、VoiceOver 朗读、Finder 交接、物理双屏、真实云占位文件或网络挂载；远端和未下载状态用 URL、策略、元数据条件测试，未抓包。
- 相关测试还覆盖开关重开、仅选择不解码、空选择与组合键、损坏与伪装文件、移走和替换、旋转裁切、滚动和缩放、原打开与定位的接收回调、拖出复制、隐藏副本及文件夹与窗口预览互斥。将旧解码结果延迟至切行、空格、Esc、暂停再恢复、受限屏、换目录、切应用、关闭任一开关、收起或失焦后返回，旧画面均不能复现。
- 核验中发现两处实际问题：只检查中心像素会漏掉小 PDF 周边的大块空白，改为按页显式缩放并检查边缘像素；空状态文字仍能拦住图像中心的滚动，改为隐藏空标签并验证命中独立滚动区。普通本地文件可能没有 iCloud 特性值，改由系统判断其是否属于 iCloud；临时样本移至工作树内的真实目录，保留拒绝符号链接的限制。

2026-12-13 北京时间，macOS 26.5 arm64、Swift 6.3。定向 Debug 与 Release 同一组各 60/60。Release 构建通过，目标和 Mach-O 最低版本均为 macOS 12.3，未在 12.3 实机运行。以下在本工作树根目录执行，不启动安装版；实绘输出到 `.build/folder-file/evidence/`。

```sh
mkdir -p "$PWD/.build/folder-file/tmp"
export TMPDIR="$PWD/.build/folder-file/tmp/"
swift test -j 4 --filter 'Folder|Preview|FileTray|SettingsNavigationTests'
swift test -j 4 -c release --filter 'Folder|Preview|FileTray|SettingsNavigationTests'
swift build -c release -j 4
xcrun vtool -show-build .build/release/DockEcho
bash .scratch/dockecho-suite/folder-files/check.sh
```
