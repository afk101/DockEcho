# 各应用右键快捷操作

可独立实施。

新建窗口适配 VS Code、Cursor、Chrome、Edge、终端、iTerm2。浏览器无痕和选择配置。终端在指定目录打开。微信和飞书快速隐藏及停用预览。Docker Desktop 面板及运行状态。对不支持的应用不干扰，避免拼接命令和全盘扫描。用真实菜单、样本和可用隔离应用验证。

## 供 09 预览隐私接入

快捷菜单按应用读写 UserDefaults 的 **excludedPreviewBundleIDs**，格式为字符串数组，缺省为空。停用时追加当前应用的完整 Bundle ID，恢复时只移除本项。微信为 com.tencent.xinWeChat，飞书为 com.electron.lark。关闭快捷菜单或隐藏应用不会清空排除项。

09 应在展示或抓图前查询同一个数组，监听偏好变化并清除已显示的预览。此工作树只保存偏好，不替代预览控制器的隐私判断。

## 供设置和鼠标操作接入

- 把 `AppShortcutSettingsPage()` 放进设置页的滚动区域。使用隔离偏好时，宿主通过 `.defaultAppStorage(defaults)` 传入同一份 UserDefaults。菜单总开关 `appShortcutsEnabled`、浏览器资料开关 `appShortcutBrowserProfilesEnabled` 默认均关闭。关闭总开关不清除子项。
- `DockActions.openNewWindow(_:)` 仍由鼠标映射自行决定何时调用，不依赖菜单开关。返回 true 表示已提交请求，不表示出现了新窗口。目录选择沿用 NSOpenPanel，仅向指定应用交付一个核验过的本地文件夹 URL。
- 两个开关都开启时，右键 Chrome 或 Edge 才读取默认位置的 Local State 索引。只使用 [本地资料目录和名称](https://github.com/chromium/chromium/blob/main/chrome/common/pref_names.h)，不扫描其他位置。受管数据目录、无法识别的索引、超过 4 MiB 或 64 条的索引不显示资料列表；选择时重新核对名称和目录身份。无痕和 InPrivate 仍受浏览器策略约束。
- 通过 [NSRunningApplication](https://developer.apple.com/documentation/appkit/nsrunningapplication/runningapplications(withbundleidentifier:)) 判断所选 Docker Desktop 应用是否已启动。启动中、路径不符或状态冲突时显示未知。只有点击面板操作才向该应用交付 [Docker 面板地址](https://docs.docker.com/ai/docker-agent/tools/open-url/)，不判断引擎状态，不请求容器接口。

## 隔离验收

用离屏右键事件和菜单点击覆盖上述操作，浅色 340 pt 和深色 520 pt 设置组用原生开关核对下一次菜单和重开结果。单独的后台 AppKit 记录器收到 10 份请求：两个编辑器各 1，两种浏览器各 3（普通、隐私、同名资料），两种终端各 1 个含中文及空格的测试目录 URL。应用身份由合成应用包核对，只有记录器实际启动。全新进程读回两个聊天应用的排除项。

隐藏和 Docker 状态使用替身，面板地址在交付边界核对；未让系统解析该地址。未打开真实应用、目录选择面板或主设置窗口，未验证正式浏览器策略、真实窗口隐藏或抓图拦截。
