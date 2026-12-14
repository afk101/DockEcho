# 文件暂存与应用图标拖放

打开「在副本中显示文件暂存」后，把文件或文件夹拖到任一副本中废纸篓前的蓝色暂存图标，松开鼠标。再点另一个副本的同一图标，在浮窗里选中并拖出。浮窗本身也接收文件。图标上的数量反映整份列表，和其他副本同步。

- 列表按加入顺序保留路径和文件身份，不复制内容，不写入偏好。重复路径只保留一次。同名文件下方显示目录，悬停可查看完整路径。
- 支持 Command / Shift 多选、⌘A 全选、Delete 移除所选、Esc 隐藏和按钮清空。拖出只提供复制，不从列表自动移除。关闭浮窗或关闭开关只隐藏，退出 DockEcho 才丢弃引用。
- 重开、重新获得键盘焦点或尝试拖出时重新核对文件。移走、失效或同路径被其他文件替换后，原引用不能拖出。混合选择里有失效项则整批拒绝；重新拖入可明确替换旧引用。
- “拖到应用图标打开”默认开，保留已保存的选择。开启后，按目标应用的安装路径打开，不使用默认处理程序。目标身份不匹配时整批拒绝。无法确认回调身份时提示失败，不改投。系统终端和 iTerm2 只接受整批已核验目录，不提供确认后放行文件的路径。废纸篓仍只接受来源允许移动的拖放。

## 集成

| UserDefaults 键 | 默认 | 消费位置 |
| --- | --- | --- |
| `fileTrayEnabled` | 关 | `DockModel.fileTrayItem`、`IconsView` 和浮窗。副本沿用 `DockController.checkPreferences()` 的刷新周期，放下时再次检查。 |
| `openFilesOnDrop` | 开 | `IconsView` 在悬停和放下时检查，不影响暂存或废纸篓。 |

1. 在设置页现有滚动容器中插入 `FileTraySettings()`，使用与运行时相同的 `UserDefaults.standard`。不需另建开关。共用组件补丁 `4dfc9a9` 和 `132a42b` 的 patch-id 相同；如果集成分支已有后者，跳过前者。
2. 在主线程调用 `FileTray.shared.show(on: screen)`，传入目标 `NSScreen`；传 `nil` 时回退到主屏。隐藏用 `FileTray.shared.hide()`。各副本默认共用此实例，不要按显示器创建数据源。关闭暂存时不执行显示操作。
3. 本轮不注册快捷键，不改菜单栏或主设置容器。后续在这些入口复用以上接口。

## 核验

2026-12-12，macOS 26.5，Apple Silicon，1 块屏幕。Release 产物的 `LC_BUILD_VERSION` 显示 `minos 12.3`。下列命令只运行相关用例，不会打开主设置窗口：

```sh
DOCKECHO_TRAY_PREVIEWS=1 swift test -c release --filter 'FileTrayStoreTests|DockFileDropTests|FileDropSafetyTests|TrashDropTests|FileTrayPanelTests|DockBadgeTests|CopyHoverSlotTests|FileTraySettingsTests|SettingsComponentsTests|TrashStateTests'
```

- 原工作树 Release 17/17。仅取 `2791ab0` 已提交源码和测试独立构建，Debug 16/16。差异是工作树原有的一条未提交测试，原样保留。起初该测试因缺少 `requiresRunConfirmation` 不能编译；现在该判定为真即拒绝，绝不弹出执行确认。
- 两个离屏 `DockWindow` 分别采用底部和左侧布局，使用同一份数据。向第一个副本放入合成文件，第二个副本的计数更新，点击后从表格取出。另用两个真实 `NSPanel` 验证不同目录分批加入、同名、长名称、重复、失效、重开、滚动、多选移除和清空。表格写入独立 `NSPasteboard`，测试接收器读回两个 URL 并复制到隔离目录，逐个比对副本和原件内容。
- 普通应用使用不执行文件的测试接收器，核对含中文空格的文件、目录、目标应用及布局变化后的拒绝。终端仅做静态审查和纯分类测试；废纸篓仅测操作协商和模拟状态，没有投递给终端、移动真实文件或清倒废纸篓。
- 设置组在独立偏好域里用两个原生 `NSSwitch` 触发操作，重建后核对取值。截图来自离屏 AppKit 视图缓存；控件呈非激活状态。设置截图是独立设置组，不是已接线的主设置窗口。
- 单独构造空拖放会话会产生 CoreDrag 清理错误，旧掩码读取方法在 Swift 中不可用。最终用例不伪造系统会话，检查本地和外部来源共用的复制配置、表格写出、接收器和磁盘结果。仍需物理双屏 Finder 拖放、真实窗口焦点与 macOS 12.3 运行联验。

截图可在 `.build/tray-previews/` 中重新生成。

![浅色暂存浮窗，多选同名文件](light.png)
![深色暂存浮窗和已失效项目](dark.png)

[紧凑深色](compact-dark.png) · [空列表](empty.png) · [浅色设置，旧版默认值](settings-light.png) · [深色设置，切换后重开](settings-dark.png)
