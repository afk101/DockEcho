# 各应用右键快捷操作

可独立实施。

新建窗口适配 VS Code、Cursor、Chrome、Edge、终端、iTerm2。浏览器无痕和选择配置。终端在指定目录打开。微信和飞书快速隐藏及停用预览。Docker Desktop 面板及运行状态。对不支持的应用不干扰，避免拼接命令和全盘扫描。用真实菜单、样本和可用隔离应用验证。

## 供 09 预览隐私接入

快捷菜单按应用读写 UserDefaults 的 **excludedPreviewBundleIDs**，格式为字符串数组，缺省为空。停用时追加当前应用的完整 Bundle ID，恢复时只移除本项。微信为 com.tencent.xinWeChat，飞书为 com.electron.lark。关闭快捷菜单或隐藏应用不会清空排除项。

09 应在展示或抓图前查询同一个数组，监听偏好变化并清除已显示的预览。此工作树只保存偏好，不替代预览控制器的隐私判断。
