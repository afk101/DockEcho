# 在小工具里选择声音输出

打开 **小工具 → 启用小工具** 和 **声音输出**，再从菜单栏或副本里访达的右键菜单打开 **小工具…**。看 **当前** 在哪一行。点另一行的 **切换**，或把键盘焦点移到按钮后按空格。不会打开“音乐”或系统设置。[中文操作说明](../../../docs/settings.md#在小工具里切换系统声音输出)

## 同名设备切换前后

两只合成的 USB 设备都叫“录音室”。打开面板时，2 号是当前输出，没有写操作。在 1 号的按钮上按空格，受控接收器只收到一次请求。收到默认输出变化通知并读回 1 号后，勾选移到 1 号，底部显示确认结果。

![切换前，录音室 2 号为当前输出](evidence/before-light.png)
![切换后，录音室 1 号为当前输出](evidence/after-dark.png)

- 独立开关：[浅色](evidence/settings-light.png) · [深色](evidence/settings-dark.png)。窗口未激活，开关呈灰色。滑块靠右代表开启，测试另行读取了开关值。
- [与音乐控制同时显示](evidence/panel-light.png)：有虚拟设备、长名称显示器、两只同名 USB 设备。长名称最多两行，悬停看全文。
- 316 × 290 点可用区域：[上方](evidence/compact-top.png) · [向下滚动查看拒绝提示](evidence/compact-bottom.png) · [设备全部断开，刷新后无可选项](evidence/empty.png)。图片只含面板内容，不含标题栏。

## 何时读取、何时写入

1. DockEcho 只新增一个布尔偏好 `toolsAudioOutput`，默认关。面板打开、总开关与此开关都打开且未开启演示保护时，`ToolPanel` 才启动声音工具。不调用应用激活接口。面板是非激活式 NSPanel。
2. DockEcho 通过 Apple Core Audio 的 [AudioObjectAddPropertyListenerBlock](<https://developer.apple.com/documentation/coreaudio/audioobjectaddpropertylistenerblock(_:_:_:_:)>) 观察设备列表和默认输出。事件只触发重读，不使用通知到达顺序推断当前设备。监听注册失败时不能切换，可手动刷新。
3. `AudioOutputRoute` 在串行的后台工作中通过 `AudioObjectGetPropertyDataSize` 和 `AudioObjectGetPropertyData` 读取设备。检查存活、输出方向能否设为默认值、输出流中是否有通道，再读取 UID、名称及连接类型。没有 UID 或多台共用同一 UID 时不接受。相同名称按 UID 排序编号，不展示 UID。编号随同名设备集合变化，不能代替设备身份。
4. 点 **切换** 才重新查列表、默认输出、目标 UID 和本次连接的对象 ID。原连接已失效、不再可用或已经是当前输出就不写。再次核对后，调用 `AudioObjectIsPropertySettable`，只用 [AudioObjectSetPropertyData](<https://developer.apple.com/documentation/coreaudio/audioobjectsetpropertydata(_:_:_:_:_:_:)>) 写一次系统对象的 [kAudioHardwarePropertyDefaultOutputDevice](https://developer.apple.com/documentation/coreaudio/kaudiohardwarepropertydefaultoutputdevice)。不写麦克风、独立提示音、音量、连接、配对或多输出配置。
5. 系统可能异步生效。返回成功只表示收到了请求。面板还要收到默认输出变化通知并读回目标才显示“已切换”。等待 1.5 秒后再读一次，仍不能确认就提示核对，不补发。系统后来换了输出，勾选随最新结果更新。若驱动只在内部重配通道、没发列表或默认输出变化通知，点 **刷新** 重新读取。
6. 关面板、关闭任一开关、开启演示保护或退出时，清除列表和反馈，取消在途任务，用 `AudioObjectRemovePropertyListenerBlock` 移除监听。每次重开使用新会话，旧选择、通知和迟到读数不会恢复。已经提交给 macOS 的请求无法撤回。硬件也可能在最后一次核对和系统执行之间断开。

## 验证与限制

从工作树根目录运行 [check.sh](check.sh)。默认只使用受控音频接收器；显式设置 `DOCKECHO_AUDIO_READ=1` 才另跑只读真机检查。脚本在 `.build` 中使用隔离的主目录、临时目录和独立偏好域。见[分段验证与 Release 日志](verification.txt)。

- Debug 和 Release 各通过相同的 38 项定向测试，另通过 1 项 Release 真机只读检查。Release 构建通过，`vtool` 显示 arm64 可执行文件的最低系统版本为 macOS 12.3。
- 测试从原生设置开关、状态菜单、工具面板走到按钮。空格事件只交给未显示的测试窗口。检查了面板关闭、演示保护、分开停用、重新启用、退出、外部切换、迟到回调、设备拔除、同名替换、无通道、不可用、虚拟设备、拒绝和超时。八张图均为本机 AppKit 对测试视图的离屏实绘，无真实设备名。
- 本机 macOS 26.5 / arm64 只读检查：面板列出 1 个合格输出，当前项与 Core Audio 再读一致。没有修改系统声音输出或其他系统设置。真实切换、物理插拔、蓝牙、AirPlay、显示器、硬件同名、虚拟驱动的通知时序及实际拒绝均未实测。未测可见窗口的物理 Tab 导航、VoiceOver、前台焦点和 macOS 12.3 真机。
- 无新增依赖、权限、后台服务、脚本调用或安装操作。没有修改安装版、推送或发布。使用了 macOS 26.4 SDK 的 `AudioHardware.h`、`AudioHardwareBase.h` 和 `CoreAudioBaseTypes.h`。参考 [DockDoor 的设备选择入口](https://pro.dockdoor.net/features/)、[Emil 设计建议](https://github.com/emilkowalski/skills/blob/main/skills/emil-design-eng/SKILL.md) 和 [Apple 交互设计建议](https://github.com/emilkowalski/skills/blob/main/skills/apple-design/SKILL.md)。复用项目原生分组、按钮和开关，未引入第三方实现或额外动效。
