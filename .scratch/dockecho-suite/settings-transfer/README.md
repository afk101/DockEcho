# 通用设置迁移 · 第 17 项

[中文操作步骤](../../../docs/settings.md#换一台-mac带走通用设置) · [分段验证记录](verification.txt) · [同一提交复验脚本](check.sh)

在 **通用** 页底部选 **导出设置…**。只写你明确选择的新文件，已有同名文件请换名字。在另一台 Mac 选 **导入预览…**，按项或按组勾选。点 **应用** 前不改任何偏好。缺失的行不代表删除，未勾选的行保持原值。

## 文件里有什么

DockEcho 设置格式 **v1**，UTF-8 JSON，最大 16 KiB。顶层数组依次是签名、整数版本、设置行。例如，只把主题改为深色、向上滚动改为切换到下一个窗口：

```json
["DockEcho",1,[["theme","dark"],["mouseScrollUpAction","nextWindow"]]]
```

每行是字段名和值。前四组固定导出 22 行；快捷键只写有有效录制记录的条目，最多再加 3 行。程序逐项读取与重建值，不复制原始偏好文件。

| 组 | v1 字段 | 允许值 |
| --- | --- | --- |
| 副本外观 | `theme`、`opacity`、`cornerRadius`、`showsWindowCounts` | 依次为 system/light/dark、0 至 1、0 至 36 点或 null（自动）、布尔值 |
| 鼠标操作 | `mouseClickAction`、`mouseActiveClickAction`、`mouseDoubleClickAction`、`mouseMiddleClickAction`、`mouseOptionClickAction`、`mouseCommandClickAction`、`mouseScrollUpAction`、`mouseScrollDownAction` | off、activate、toggleMinimize、newWindow、maximize、originalScreen、reveal、previousWindow、nextWindow |
| 窗口预览 | `windowPreviewDelay`、`windowPreviewSkipSingle`、`windowPreviewLayout`、`windowPreviewSize`、`windowPreviewSort`、`windowPreviewOriginalFirst`、`windowPreviewSelectedSide` | 依次为下述延迟、布尔值、automatic/thumbnails/list、160/220/300 点、system/title、布尔值、left/right |
| 文件与拖动 | `folderPreviewDelay`、`folderPreviewSort`、`dragHoverWindowDelay` | 依次为下述延迟、added/modified/name、0.4/0.6/0.9/1.2 秒 |
| 全局快捷键 | `shortcutToggleCopies`、`shortcutOpenFileTray`、`shortcutOpenWindowSearch` | 每行 4 个值：[字段名，物理键码，Carbon 修饰键掩码，是否启用]。只接受字母、数字或空格，加至少两个修饰键 ⌃ ⌥ ⇧ ⌘。 |

窗口和文件夹延迟只接受 0、0.15、0.3、0.5、0.8、1 秒。布尔值必须是 true 或 false。空文件、空列表、重复行、未知字段、其他版本、类型不符或越界都会拒绝整份文件。每次最多读取 4096 字节，临界值最多多读 1 字节用来判断是否超限。只用本机普通文件，不跟随链接，不主动下载云端占位符。写入用独占新建；磁盘异常时请检查是否留下不完整的新文件。

不迁移屏幕标识和每屏配置、设备和声音输出、演示和隐私规则、历史、文件内容、路径、项目、应用资源、浏览器资料、暂存、固定窗口或别名、登录项、权限、天气和其他工具配置。不会启用对应功能、访问网络、执行命令或安装应用。

## 应用时的规则

- 预览来自一次后台读取。确认时不再根据路径读取文件；先复核本机原值和有效值。期间有变动就跳过，重新预览后再选。若外观记录包含当前版本无法保留的字段，也不修改它。
- 外观四项合并到本机现有的同一份记录，只通知一次。窗口和文件偏好先回读，再更新正在用的预览模型。鼠标和拖动停留时长在下次操作读取。没有开启预览或拖动的电脑仍需手动开启。
- 暂存或窗口搜索没启用时，不接管对应组合。勾选的组合重复、与其他本机组合冲突、系统拒绝注册时保留旧键。启用的组合先拿到新注册，再核对偏好写入，成功才释放旧键。停用组合不向系统注册，日后开启时再查系统占用。
- 各项单独报告。成功项不会因为另一项失败而回滚。确认时重新检查不能代替跨进程事务；同时修改设置时，以结果及重新打开后的值为准。
- 开启演示保护时，设置窗口收起选择框，丢弃预览、选择和迟到结果。退出后不会重放。已交给系统的文件写入不保证能撤回。
- 沿用原生分组、复选框、按钮、语义色和键盘，不新增动画。参考 [DockFix 5.5 的设置迁移入口](https://www.dockfix.app/changelog)、[Emil 交互建议](https://github.com/emilkowalski/skills/blob/main/skills/emil-design-eng/SKILL.md) 和 [Apple 界面建议](https://github.com/emilkowalski/skills/blob/main/skills/apple-design/SKILL.md)。未引入外部代码、依赖或文件关联。

## 原生实绘和限制

AppKit 只绘制本程序未显示的设置窗口内容。浅色为 800 × 560，深色为 680 × 420。入口已滚到通用页底部。预览页勾选 4 项，应用 3 项，冲突快捷键保留。未激活窗口的控件呈灰色。

| 步骤 | 浅色 | 深色 |
| --- | --- | --- |
| 通用页入口 | [导出与预览](evidence/entry-light.png) | [小窗口入口](evidence/entry-dark.png) |
| 选择 | [外观与鼠标](evidence/preview-light.png) | [固定确认区](evidence/preview-dark.png) |
| 应用 | [逐项结果](evidence/results-light.png) | [首屏](evidence/results-dark.png)、[滚动到快捷键冲突](evidence/conflict-dark.png) |

从仓库根目录运行 `bash .scratch/dockecho-suite/settings-transfer/check.sh`。输出目录是 `.build/transfer-7659931185/<完整提交号>/`，含 Debug、Release 原始日志、发现和执行的逐名清单、两个进程分别写和读的日志。默认不触及硬件。已有辅助功能权限时，可设 `DOCKECHO_TRANSFER_RECEIVERS=1` 重建并仅操作本树的禁止激活接收器。另设 `DOCKECHO_AUDIO_READ=1` 只读核对实际默认输出；不尝试真实切换。

仅主动前置的 `CustomLimitWindowTests` 不进入上述整轮命令。以 `SettingsNavigationTests` 的真实侧栏键盘与非法输入、`SettingsSuiteTests` 的十页控件和重建、`TransferDetailTests` 的键盘和演示撤回作离屏替代。不能据此断言前置、实际系统选取框、物理 Tab、VoiceOver、全局热键占用、真实多屏和插拔、系统授权、真实声音切换或 macOS 12.3 运行通过。面板测试替代了系统选文件的返回值，读写的仍是磁盘内容。重开指两个独立 XCTest 进程，不是重启安装版。

构建前先另存工作树已有的 `DockEcho.app` 和 `dist`。使用 `SIGN_IDENTITY=- ./scripts/package.sh`，再运行 `bash .scratch/dockecho-suite/integration/verify-package.sh`。不带安装参数，不启动成品。临时签名只用于本地核验，不是正式签名、公证或发布。
