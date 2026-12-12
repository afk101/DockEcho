# 接入窗口预览

在设置中心的“窗口预览”滚动详情区嵌入 `PreviewSettingsPage(preferences: previews.preferences)`。这里的 `previews` 是 `AppDelegate` 已持有的 `PreviewController`。将这份偏好传给设置窗口，不要创建第二个控制器。页面不自带外层滚动视图。

- 状态菜单和设置页共用原键 `showWindowPreviews`。默认开启，首次悬停延迟 0.3 秒，单窗口也显示。默认单击移到本屏，Option 单击留在原屏。关掉开关会立即收起面板，其他选择在下次预览时读取。
- “本屏”指鼠标使用的程序坞所在屏。组内默认沿用系统顺序，也可以按标题排序。自动布局在窗口超过 8 个、缩略图放不下或可用宽度不足时使用列表。列表只在开启悬停放大且停在有效窗口上时请求大图。
- 两种布局都有右键菜单和操作按钮。填满、平铺以本屏为目标。指定屏幕按显示器 ID 定位，执行时重新核对。普通点击、Option 点击和菜单动作通过主队列接入 `WindowActions`。
- 收起调用 `previews.hideNow()`：取消待显示、待放大、缩略图任务及关闭复查，清空视图。系统已开始的单次截图不保证立即停止，迟到的结果不会写回。隐私策略需在未来单独接入，不能仅依赖隐藏视图阻止抓图。

## 本机验证

在仓库根目录执行：

```sh
swift test -j 4 --skip CustomLimitWindowTests
swift build -c release -j 4
bash .scratch/dockecho-suite/preview/check.sh
```

本轮离屏测试 39/39，Release 通过，Mach-O 最低系统为 12.3。跳过的旧设置窗口测试会主动激活应用。设置页测试在独立 UserDefaults 域中操作 4 个原生选择器及 4 个开关，并重读保存值。

原面板在 300×220 点的样本中为 50 个窗口生成 6584 点高的内容，无滚动区，收起后还保留 50 项。现有测试对自动、缩略图、标题列表逐个滚至第 50 项，再切换回首项。布局覆盖三种显示器尺寸、程序坞底部/左侧/右侧、两端锚点和三档缩略图尺寸。宽屏首次验证发现滚动条占用宽度没从列数预算中扣除，修正后检查所有组合。深色样本另发现屏幕标签没有随外观变色，改为动态文字色与独立透明度，并加入回归测试。

截图来自本机隐藏的 AppKit 窗口和视图缓存。缩略图取自自建窗口的视图，分屏数据是可控样本。列表末项按 AppKit 命中结果投递 Option 鼠标事件，不向系统投递。可见窗口、真实跨进程抓图和实际跨屏搬移不能用这些结果代替。

| 内容 | 浅色 | 深色 |
| --- | --- | --- |
| 设置页 | [480 点](evidence/settings-light.png) | [340 点](evidence/settings-dark.png) |
| 分屏缩略图 | [浅色](evidence/sample-grid-light.png) | [深色](evidence/sample-grid-dark.png) |
| 320×310 点列表 | [首项](evidence/sample-light.png) | [首项](evidence/sample-dark.png) |
| 滚动到第 30 项 | [末项](evidence/sample-last-light.png) | [末项](evidence/sample-last-dark.png) |

**待前台空闲时补验**：`bash .scratch/dockecho-suite/preview/check.sh --live`。此分支已编译，未运行。它会启动独立测试应用，创建三个窗口，执行点击、菜单、最小化、平铺和关闭等操作。只应在允许短暂切换前台时运行。抓图拒绝路径用无结果的测试服务模拟，不重置系统权限。只有一块物理屏时，移动到本屏不构成跨屏实测。
