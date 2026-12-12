# DockEcho 功能扩展与交付标准

用户希望一次实现上轮建议，并能在中文设置中个性化配置。保持 macOS 12.3 起的兼容性，不替换系统 Dock，不引入新的常驻依赖。

## 可见结果与验证

- [设置中心与通用控件](issues/01-settings.md)
- [窗口动作](issues/02-windows.md)
- [每屏偏好与外观](issues/03-displays.md)
- [跨屏暂存与文件拖放](issues/04-tray.md)
- [文件夹快速浏览](issues/05-folder.md)
- [项目和目录菜单](issues/06-projects.md)
- [各应用右键快捷操作](issues/07-apps.md)
- [登录、更新与键盘快捷键](issues/08-system.md)
- [预览交互与隐私](issues/09-preview.md)，依赖 02
- [鼠标快捷操作](issues/10-mouse.md)，依赖 02、07
- [自选小工具和启动菜单](issues/11-extras.md)
- [设置接入、运行联动与验收](issues/12-integrate.md)，依赖 01、02、03、04、05、06、07、08、09、10、11

## 共同约定

- 对照 [Emil 设计规范](https://github.com/emilkowalski/skills/tree/main/skills/emil-design-eng) 和 [Apple 设计建议](https://github.com/emilkowalski/skills/tree/main/skills/apple-design)，用系统字、清晰分组、语义色、连续圆角和适量留白。高频操作立即响应，遵守减少动态效果和透明度。支持明暗外观，长文案不截断关键操作。
- 默认沿用旧选项和行为。额外权限、外部请求、快捷键及改变习惯的动作按需开启。禁止写入系统 Dock 偏好、重置隐私权限、影响日常窗口或清除真实文件。
- 设置使用 UserDefaults，复用原键。新增键、默认值、布局及范围集中在项目常量文件或 Constants 目录，真实功能和控件共用。新控件必须能改变运行行为，下一次操作和重启后都有效。
- 按公开行为验证。先检验缺失，再验证真实菜单、按钮、拖放、文件、窗口、快捷键和设置重开结果。跨组件联调包括原生 Dock 与副本、缺权限、无数据、超长内容和显示器边界。使用隔离数据，无法覆盖的设备或权限如实记录。每个小改动检查暂存差异并在本地提交。
