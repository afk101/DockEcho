# DockEcho 1.2.2

Your Dock, echoed on every screen. DockEcho mirrors the macOS Dock on every display except
the one currently showing the real Dock (an option in the menu bar menu adds that one too),
and shows window previews above the icons of the real Dock and of every copy.

*Imagined by Daniel Glazman, created by Anthropic Claude.*

[中文设置指南](docs/settings.md) · [十页实绘和本机构建验收](.scratch/dockecho-suite/integration/README.md)

This checkout integrates the new settings locally. Its existing version number is unchanged;
this is not a new published release. For a local build without installation or launch, run
`SIGN_IDENTITY=- ./build.sh`. The archive and validation steps are in the acceptance notes.

## Build
Requirements: macOS 12.3+, Xcode 15+ or the matching Command Line Tools (`xcode-select --install`).

    ./build.sh --install

This builds DockEcho.app, copies it to `/Applications` (quitting and replacing any copy that
is running) and launches it from there. Plain `./build.sh` only builds the app in the project
folder.

**Run DockEcho from `/Applications`.** macOS ties the privacy permissions (Accessibility,
Screen Recording) to the app and to where it is launched from. Launched from the project
folder, the app is replaced at every build; a downloaded copy may even be run by macOS from a
hidden temporary location (Gatekeeper's "app translocation"). In both cases the permissions
can look granted in System Settings and still not work, and the window previews stay empty.
A stable location and signing identity help keep the permissions valid.

From the menu bar, choose **DockEcho 设置…**. Its Chinese sidebar covers general options,
recent projects, app shortcuts, window previews, privacy, displays and appearance, files and
tray, mouse actions, system and keyboard shortcuts, and tools. The first four general toggles
also appear in the menu, alongside About, Dock Settings…, Refresh Dock, Permissions,
Copy Diagnostics and Quit. Enabling the file tray or tools makes its entry appear in the menu.
The update check and optional weather searches contact GitHub and Open-Meteo only on request.
Music controls use Apple Events only when clicked and may require Automation permission.

Press **⌘F** in Settings to search **全部** (all pages, the default) or **本页**.
Use ↑/↓ and Return to find a control, or Esc to cancel. Searching for a disabled
feature points you to its prerequisite without switching it on. Only settings labels
and keywords are searched. Queries are not saved.

With VoiceOver on, pause in the search field to hear the search scope and
number of matches, or that nothing matched. Use ↑/↓ to hear the selected
position, setting and category without leaving the field.

For a long task, enable **系统与快捷键 → 睡眠 → 临时保持唤醒** (off by default),
then start it from the status menu. It prevents idle system sleep for 30 minutes
by default (also 15, 60 or 120), not display sleep or locking.

Under **通用 → 迁移通用设置**, use **导出设置…** to save a new local JSON file.
On the other Mac, choose **导入预览…** and check only the changes you want.
Conflicting shortcuts stay unchanged. No paths, history, app resources, display or
device identities, permissions or login items travel with the file. Version 1 still
includes only the show/hide copies, tray and window-search shortcuts. The pinned-window,
focused-window move, adjacent-display focus, same-screen window cycle, previous window,
tools, presentation protection and copy browsing shortcuts stay local.
See the [v1 field list and native previews](.scratch/dockecho-suite/settings-transfer/README.md).

Under **系统与快捷键 → 全局快捷键**, switch off a recorded shortcut to keep its
key combination for later, or click **删除** to remove it. If **未能保存** appears
when recording, switching or deleting a shortcut, the change did not take effect.
The message tells you whether the previous shortcut is still active.

In **小工具**, enable **启用小工具** and **声音输出** (both off by default). Open **小工具…**
from the menu bar or the Finder menu on a copy. **当前** marks the default output. Click **切换**
next to a device, or focus its button and press Space, to change the macOS default output.
Music controls are independent. Closing the panel or enabling presentation protection stops
observation and clears device names. See [native views and verification](.scratch/dockecho-suite/audio-output/README.md).

To open tools by keyboard, enable **小工具 → 启用小工具**, then record
**系统与快捷键 → 全局快捷键 → 打开小工具** (unassigned by default).
**打开时定位** selects **顶部** (default), **声音输出** or **应用启动器**
on the display under the pointer. A disabled component brings you back to the top
with a notice. Opening the panel neither switches audio nor launches an app.
The ordinary menus ignore this shortcut setting. Press Esc to close.

Before sharing your screen, open the DockEcho status menu, select **演示保护** with
the arrow keys and press Return. Look for the shield and checkmark. The same switch is
in **预览隐私**. It starts off and remembers your choice across restarts. On all displays
it dismisses previews, search, pinned windows, drag-to-focus, the tray, launch groups
and tools. It hides recent and pinned projects, browser profiles, file icons, badges and
window counts on copies. App icons and basic actions remain available.

For a one-way shortcut, press **⌘F** in Settings and search for **开启演示保护**
under **系统与快捷键 → 全局快捷键**. Press Return, then Space to record a
combination (unassigned by default). Pressing it again or holding it down never
turns protection off. Use the status menu or **预览隐私** to turn it off.

**Check the native Dock before sharing.** Stopping the backdrop exposes it. DockEcho
does not hide other apps or system notifications, stop a meeting or recall requests
already sent to macOS. Turn protection off after sharing. Your previous switches and
exclusions still apply. Open panels again or hover afresh to see their contents.
See the [coverage matrix and native screenshots](.scratch/dockecho-suite/presentation/README.md).

Enable **系统与快捷键 → 窗口搜索** to search open windows in the current Space. Use **搜索窗口…**
in the menu or record a shortcut. Type an app name or window title, use the arrow keys and
press Return to restore and focus the selected window on its original display. Escape cancels.
**按匹配程度排序** puts exact matches first, then prefixes, then other matches.
Once you choose a row, new results go at the end until you edit the query or filters.
**突出显示匹配文字** marks matches in both the app name and title. Both settings
start on and stay on this Mac. Turn either off without changing which windows match.
Toggle **仅本屏** (⌘1) to limit results to the display where you opened the panel, or
**仅最小化** (⌘2) to show minimized windows. Combine both with your search text.
Both filters start off each time you open the panel.
For same-title windows, set **位置示意** to **仅同名** or **全部** (default: off).
The outline uses window bounds, not pixels. Minimized and spanning windows have no map.
With **⌥回车移至本屏** enabled (default: off), Option-Return moves a movable window
from another screen to the display where you opened search. Plain Return still
focuses it in place. Cross-display undo applies if enabled.
Enable **允许最小化所选窗口** (off by default) to click **最小化** or press
Control-Return in search. The selected window minimizes without first switching
to its app. The query and keyboard focus stay in search. The row changes only
after confirmation. Spanning windows and windows of uncertain origin are skipped.
Search uses Accessibility, respects preview privacy rules and saves no title history.
See [local verification and screenshots](.scratch/dockecho-suite/window-search/README.md).

To look up an app’s menu commands, turn on **应用快捷操作 → 菜单命令 → 启用菜单搜索**
(off by default). Choose **搜索菜单命令…** from the menu bar for the frontmost app,
or right-click a running app on a copy to look up that installation. Type a command or
part of its path. Use ↑/↓ to select, ⌘C to copy its shortcut and Esc to close. Run the
command in the original app. DockEcho only reads common menus exposed through Accessibility
and saves no search history. Recent files, window lists and unrecognized submenus are
skipped. If any connected screen is protected, lookup is unavailable.
See [supported menus and native screenshots](.scratch/dockecho-suite/menu-search/README.md).

If two windows have the same title, turn on **窗口预览 → 启用固定窗口** (off by default).
Right-click one window in its preview and choose **固定窗口…** to give it an optional alias.
The pin icon on a copy and **固定窗口…** in the menu bar share a list of up to six windows.
Use ↑/↓ and Return to focus the exact window on its original display, even in **本屏运行项**.
Pins respect preview privacy. They never reconnect by title and are cleared when you switch
Spaces, turn off the feature or quit. To open the list on the display under the
pointer, record **系统与快捷键 → 全局快捷键 → 固定窗口** (unassigned by default).
It works without the copy icon. The switches and shortcut persist, not the pins.
See [pinning controls and local checks](.scratch/dockecho-suite/window-pins/README.md).

**最近项目** sets a per-app limit. Stable Visual Studio Code is enabled by default;
Cursor, Xcode, Finder and pinned items are opt-in. Choose a preset (0–7, 10, 15, or 20), or type a whole number from 0 to
500. The default is 5; 0 hides the list and skips reading history. Presets save immediately.
Typed values save on Return or when editing ends; invalid entries leave the last limit in place.
The next right-click uses this limit. Pinned items are separate and still appear at zero. **Dock Settings…** (⌘,)
still opens the macOS Desktop & Dock pane.

Turn on **最近项目 → 项目查找** (off by default) to use **查找项目…** from the
app’s right-click menu on a copy. Search the available pinned and recent items
by name and path (default) or name only. Press Return to open or Esc to cancel.

For a local folder in VS Code Stable, click **在新窗口打开** or press ⌘↩ to
ask the selected installation to open it in a new window. Return alone still
opens it as usual. To hide the button and disable the shortcut, turn off
**显示“在新窗口打开”** (on by default) under **项目查找**.

Enable **最近项目 → 项目启动组** to group local projects, Finder folders, files and apps.
Choose the exact app for a project or file. Open **项目启动组…** from the menu bar or
right-click Finder in a copy. Switching groups never launches anything. Choose **打开这组**
for checked resources, **打开** for one resource, or **只重试失败项** to retry only checked failures.
With **在副本显示启动组入口** enabled (default: off), **点击时显示** chooses
the last selection (default) or a specific group. Click the copy icon to show the
panel, not to launch resources. Reselect a group if the chosen one is deleted.
See [verification and screenshots](.scratch/dockecho-suite/launch-groups/README.md).

Bundle identifier: `com.glazou.DockEcho` · Version: 1.2.2

## Multiple displays (fixed in 1.2)
- One copy per display, identified by its display ID: plugging, unplugging or rearranging
  displays keeps the existing copies, adds or removes only what changed, and is applied once
  macOS has finished reconfiguring (a first pass after 0.3 s, a second after 1.5 s).
- By default the display without a copy is the one that currently shows the real Dock. macOS moves the
  real Dock to another display when you push the pointer against its bottom edge; DockEcho
  follows it (through the Accessibility API, checked every second). Without Accessibility
  access, the primary display is assumed.
- Right-click an app on a copy and choose **设置此屏副本…** to open **显示器与外观**
  with that display selected. Opening the page leaves its settings unchanged.
- Check **副本状态** under the display picker in **显示器与外观**. If no copy is visible,
  choose **查看副本状态…** in the menu bar. In Settings, ⌘F also finds **看不到副本**.
  [Reading the status](docs/settings.md#先让副本显示在想用的屏幕上) does not enable a copy.
  If you still need to report a problem, **Copy Diagnostics** lists the displays, copies and frames.

If an already visible same-display copy loses its local backdrop, the native Dock
returns. After a confirmed connection interruption, waking the Mac or display,
reconnecting the display or restoring eligibility can trigger a fresh attempt.
A blank display needs a wake signal. The copy returns only after a new, complete
frame. If both retries are interrupted before the stream stabilizes, use
**仅重试本屏** beside **副本状态** for one attempt on that display. This neither
changes settings nor requests permission. A user stop, unconfirmed access or
an unexplained failure does not trigger automatic recovery.

In **显示器与外观**, every display starts on **跟随全局**. Choose **全局样式** to change
the theme, material, tint, border, opacity and corner radius for those displays. To
change just one, select it at the top and choose **本屏样式 → 本屏自定**. The first
time, you start with your global choices, not temporary accessibility overrides.
Switching back to **跟随全局** applies global changes immediately and keeps your
custom style for next time. **主题 → 跟随系统** follows macOS light or dark mode
independently. Window counts and both app marks remain global.

**外观预览** shows the selected scope even when no copy is visible. Its sample uses
local icons, not a desktop capture. The sample backdrop isn't saved. Press **⌘F**
and search for **全局 主题** or **本屏 主题**. Search points to the required controls
without changing the display or enabling customization. Per-display styles stay on
this Mac and require a stable display ID. **恢复默认外观** resets global settings only;
**恢复此屏默认设置** also clears that display's saved style.

Search for **外观预设** to try the default shelf (**原样**), warm solid paper
(**暖纸**) or dark translucent mist (**夜雾**). Only the sample changes until you
click **应用**. Use **取消** to discard a preview or **撤销** to undo the latest
application in the same scope. For one display, choose **本屏样式 → 本屏自定**
first. Even **原样** leaves window counts and both app marks alone. Manual
shelf edits, changing scope or display, and leaving the page clear the undo.

Select a display and search for **对齐** to align its copy left, center or right
(top, center or bottom for side copies). **距屏边** sets the gap from the screen
edge to the resting shelf, from 0 to 16 points. The default is centered with a
4-point gap. Use **布局示意** to check the result. A full shelf uses the entire
available edge, and a copy over the native Dock keeps the default alignment and
gap without overwriting your choices. To reveal a hidden copy, point to the
physical screen edge near the shelf. Clicks in the gap pass through.

Under **自动隐藏**, set **出现延迟** (reveal) and **收起延迟** (retract)
separately for each display. Reveal follows macOS by default. Choose **立即**
for the next pointer check on an outside edge or **0.3 秒** to ignore brief passes.
Where another screen touches that edge, **减少跨屏误触** (on by default) waits
at least **0.15 秒** before revealing the copy. Set **接缝最短停留时间** to
0.1, 0.15 or 0.3 seconds. A longer reveal delay still wins. Turn the switch off
to use the original delay everywhere on that display.
Retraction waits 0.15 seconds by default; try 0.4 or 0.8 seconds for more time
to reach a preview. Hover over **延迟示例** to try the timing without waking a
copy. It simulates a shared edge when protection is on. These choices stay
saved but don't affect overlap hiding or the native Dock display.

Select a display and search for **图标间距** (icon spacing). Choose **紧凑** (compact),
**标准** (standard, the default) or **宽松** (loose) independently of the shelf style.
**图标大小** keeps your choice or follows macOS. **实际** shows the resting icon size
on an existing copy. A long row can shrink to 16 points without changing your setting.
If it still won't fit, use the arrows beside the page number at the right of a bottom
copy or the foot of a side copy. The page belongs to that copy only. Scrolling over
an app still runs its assigned action, and number shortcuts keep their original slots.
On a very short edge, **更多** (More) lists the available items instead. The controls
disappear when the row fits again.

Search for **图标悬停放大** to follow the system Dock (default), turn off icon
magnification or choose **自定** for this display. **放大倍数** starts at 1.35× and
ranges from 1.10× to 2.00× in 0.05× steps. It multiplies the actual resting size
after the row fits, up to 128 points. Switching modes or turning on Reduce Motion
keeps the saved factor. Turning off icon magnification doesn't turn off names or
window previews.

Search for **悬停名称** under **显示器与外观 → 所有副本的外观**. Choose **原样**
(immediate, the default), **停留后** (wait 0.25 seconds for the first name,
then switch immediately between neighboring icons), or **关闭** (no pointer
labels). Try either sample icon in Settings. This choice applies to all copies
on this Mac, not the system Dock, keyboard browsing or preview delays.

Under **底板材质**, choose **实色** to block the backdrop. Switch back to **半透明**
(default) to restore the saved opacity, including 0%. Reduce Transparency on macOS
forces a solid shelf without changing either setting. The material stays on this Mac.

Search for **底板边线** to keep the original edge (**原样**, the default), remove it
(**无边线**), or use a one-pixel (**细边线**) or one-point (**清晰边线**) border.
Increase Contrast uses the one-point border on visible shelves only. Turn it off
to restore your choice. This setting stays on this Mac.

Press **⌘F** and search for **底板投影**. Choose **轻柔** for a soft shadow
around each copy’s shelf, or **无** (default) to turn it off. The shadow fades
with the shelf and disappears at 0% opacity. Reduce Transparency uses a solid
shelf. Increase Contrast temporarily replaces the shadow with a clear border.
The choice stays on this Mac, applies even to custom shelves and is unaffected
by presets. **恢复默认外观** turns it off.

**底板着色** defaults to **无** (no tint). Follow **系统强调色** or pick **自选颜色**
and click the color well. **着色强度** adjusts either material from 0% to 25%
(initially 12%). Switching tint off keeps the last strength and custom color on
this Mac. **恢复默认外观** resets the global tint and its saved color and strength.

In **显示器与外观 → 运行应用**, each display defaults to **镜像全部**. Choose **本屏运行项**
to show unpinned running apps only when they have visible windows on that display.
Choose **隐藏未固定** to hide the unpinned running section even without window data.
Pinned apps keep their running marks and use the same window counts as **镜像全部**.
Notification badges and files are independent. For pinned apps only, also set
**最近应用 → 隐藏** on that display. These per-display choices stay on this Mac.
Use **全部运行应用** in the status menu to reopen apps even with no visible windows.
**隐藏指定运行项** (off by default) hides selected unpinned running apps on this
display only. Its list still applies when you switch back to **镜像全部** or **本屏运行项**.
Under **所有副本的外观 → 前台应用**, keep the
running dot (default) or choose a short line or accent line for the frontmost
app when its running icon is present.
See the [illustrated comparison and sampling limits](.scratch/dockecho-suite/running-apps/README.md).

To distinguish apps hidden with ⌘H, choose **所有副本的外观 → 运行标记 → 隐藏时空心**.
An existing dot becomes a ring only when macOS reports that every instance of
that installation is hidden. Minimizing a window, closing the last one or moving
it to another display does not count. The frontmost line still takes priority.
Presentation protection and uncertain state keep the original mark. Turning off
running indicators in macOS hides both shapes. The setting stays on this Mac;
**恢复默认外观** returns it to **原样**. It never hides or restores apps.

To hide only the recent apps section and its divider on a presentation display,
select that display in **显示器与外观** and choose **最近应用 → 隐藏**. Pinned and
running icons still follow their own rules, even for the same app. **跟随系统**
(default) respects the system Dock’s recent apps and running-only settings.
This does not clear history or change the system Dock or other copies.

Under **显示器与外观 → 显示器**, select a display and set **本屏通知角标** to
**数字** (default), **仅圆点** or **隐藏**. By default, **仅圆点** shows a dot
only for nonzero counts. Turn on **包括系统圆点** to also show a dot when the
app’s entire badge on the native Dock is **•**. This choice stays on this Mac
for that display and applies only in **仅圆点**. Only the upper-right badge changes.
Reading badges needs Accessibility. Presentation protection hides them on all copies.

In **显示器与外观 → 固定工具集**, enable custom pin sets, create a set and add local apps.
Use **上移** and **下移** to order them. Select a display above and choose **本屏工具集**.
Choose a set to keep it on this display, or **跟随全局** (default) to follow the global
choice. Switching from the menu bar or a copy’s Finder menu changes only the copies
that follow global. **跟随系统** uses the system Dock for those copies.

To start from your Dock instead of an empty set, choose **从系统固定项新建…**.
Check the apps in Dock order, the skipped entries and the group name, then click
**创建工具集**. If the pins or installations changed, choose **更新预览** and
review the list again. This is a one-time copy. It leaves the system Dock and
every selection alone. Select the new set under **全局** when you want to edit it.

To separate work apps from chat apps, check **在此项前分隔** under the first chat app.
The line follows the app when you move or swap it. It takes no number and never
appears before the first available pin or at the start of a page. Uncheck the box
to remove the line from all copies using this set.

After moving or updating an app, press **⌘F** and search for **重新选择**.
On the **已失效** row, click **重新选择…** and select a local installation with
the same bundle identifier. Check the old and new paths, then choose **确认修复**.
This also works after an update at the same path. The slot, shortcut number and
separator stay in place on every copy using this set. Nothing launches.

DockEcho remembers each display’s choice across restarts and reconnections. Deleting a
set returns its displays to **跟随全局**. Turning off custom pin sets restores system pins
on every copy without forgetting the choices. Neither action edits the system Dock,
starts apps or quits them.
Enable **允许右键固定** to append a running app to this copy’s active custom set
from its right-click menu. **包括最近应用** also allows recent apps. Both default
to off. Every display using that set reflects the change.
See [native views and verification limits](.scratch/dockecho-suite/pin-sets/README.md).

To insert a pin without swapping, right-click a custom pin on a copy and choose
**整理工具集**. Drag within the outlined pins on this page. Release at the accent
line to save. For example, drop D before B to turn A/B/C/D into A/D/B/C.
All copies using this set and their number shortcuts update together. Drag out
to cancel the move. Press **Esc** or choose **完成** to exit; saved moves stay.
This needs at least two consecutive valid pins and no extra switch.
[Details and limits](docs/settings.md#拖动整理工具集)

To reorder two pins, enable **显示器与外观 → 固定工具集 → 允许右键交换位置**
(off by default). Right-click a custom pin on a copy and select **交换位置**
then another app in the same set. **交换目标范围** limits destinations to
**前 9 位** (default) or **整组**. All copies sharing the set and their number
shortcuts follow the new order. This does not require **允许右键固定**.

To open a pinned app by number, choose modifiers in **系统与快捷键 → 全局快捷键 → 本屏固定应用**
(off by default). Press them with **1–9** for the corresponding slot in the custom set on
the display under the pointer. Missing apps keep their numbers. System pins and running
apps outside the set never count. See [examples and limits](docs/settings.md#按数字打开本屏固定应用).

To browse **apps across pages**, including unpinned ones, record **系统与快捷键 → 全局快捷键 → 浏览本屏副本**
(unassigned by default). Press the shortcut with the pointer on a display that already shows a copy.
Start on the current page and follow the focus ring and app name: use ←/→ along the
bottom or ↑/↓ on either side. If only **更多** fits, the shortcut opens its menu (↑/↓).
Return opens the selected installation directly. Esc exits without opening anything.
With **用方向键选择窗口** on (default), press the arrow pointing into the screen
(↑ from the bottom, → from the left, ← from the right) to list that app’s windows.
Use ↑/↓ to select, Return to focus on the original display, or Esc to return to the same icon.
The list uses Accessibility and follows window preview privacy and display scope.
If no window qualifies, the icon stays selected; nothing launches.
The selection stays on that display. The shortcut never reveals a hidden copy, takes over the
macOS Dock or runs during presentation protection. [Details](docs/settings.md#用方向键浏览本屏副本).

## Windows under a copy
macOS keeps filled, zoomed and tiled windows clear of the real Dock only: on the other
displays, they end up under DockEcho's copy. **为程序坞留出空间** (Keep Windows Clear of the Copies, on by
default) shortens the windows of the active app that are snapped to the Dock's edge of a
display with a copy, so they stop at the copy's shelf. Windows placed by hand elsewhere are
left alone, as is everything while a mouse button is down (drag, live resize) and while the
Dock auto-hides. Needs Accessibility access.

To keep one app’s edge-aligned windows at their original size, add it under
**通用 → 例外应用**. This list starts empty, applies by app identifier across
displays and does not change preview privacy.

For a video editor or another app that needs the whole display, select its screen in
**显示器与外观** and turn on **窗口重叠时隐藏** (off by default). A copy retracts when a
visible window overlaps its shelf and returns when the window moves away. Point to the
screen edge near the icons to reveal it temporarily. This replaces ordinary auto-hide and
suspends window fitting on that display without changing the saved choices. A display
with this option always yields to the native Dock. Presentation protection pauses overlap
checks and keeps eligible copies visible; hiding all copies still takes precedence.
See [native views, sampling rules and local checks](.scratch/dockecho-suite/overlap/README.md).

To make room only for native macOS full screen, choose a display in **显示器与外观**
and enable **原生全屏时收起副本** (off by default, saved on this Mac). DockEcho uses
Accessibility to confirm the window on that display. Zooming, filling or tiling a
window won't trigger this setting. The copy, its preview and reserved space go away
together. On exit, the usual visibility rules apply again. A copy over the macOS
Dock waits for a fresh backdrop. [Details and limits](docs/settings.md#只在原生全屏时收起副本).

## Clicking an icon in a copy
- Running apps are activated through LaunchServices, like the real Dock (which also sends the
  app a "reopen"): since macOS 14, `NSRunningApplication.activate()` is ignored when called from
  an app that is not active, and DockEcho usually runs in the background.
- **鼠标操作 → 有多个窗口时先选** (off by default): with window previews enabled, a plain
  **按原方式打开** click on a copy lets you pick from two or more eligible windows of that
  installation. The picker respects preview privacy and display scope. It skips the hover
  delay, not the double-click interval. Pick a window to focus it in place, or press Esc
  or click outside to cancel. If the picker is unavailable or fewer than two windows qualify,
  the usual click runs. Custom actions, including a separate front-app action, still win.
- **在点击图标的屏幕打开应用** (Open Apps on DockEcho's Display, off by default): when the app has no window on the
  display whose copy was clicked, its main window is moved and centered there (shrunk if
  needed); if it already has one there, that window is raised. For an app being launched,
  DockEcho waits up to 15 s for its first window. Needs Accessibility access; the menu shows
  **检查辅助功能权限…** when macOS has not confirmed access.

## Recover one offscreen window

Enable **通用 → 屏外窗口 → 启用找回屏外窗口** (off by default). Put the pointer on
the destination display and choose **找回屏外窗口…** from the status menu. Filter by
app or title. Use ↑/↓ and Return to center one window, or Escape to cancel. Check its
old coordinates and number to distinguish same-title windows. **会缩小** means the
window needs to shrink to fit. Turn on **只找回能保留原大小的窗口** to skip those.

Only movable standard windows entirely outside all displays on the current Space
qualify. Recovery needs Accessibility, not Screen Recording. It respects preview
privacy and does not list windows when a display exclusion or mirror protection
makes the unknown source unsafe. It never restores a layout or replaces move undo.
See [native views, actual AX frames and limits](.scratch/dockecho-suite/offscreen/README.md).

## Cycle through one app’s windows on the same display

Record **系统与快捷键 → 全局快捷键 → 本屏同应用下一窗** (unassigned by default).
Focus a window and press the shortcut to bring the next ordinary window of that
app to the front. The **focused window**, not the pointer, determines the display.
For example, with two windows on the left and one on the right, repeated presses
on the left alternate between those two, even with the pointer on the right.

Windows must be on the current desktop and entirely on that display. Covered
windows count; minimized, full-screen and spanning windows do not. With fewer
than two eligible windows, nothing happens. This requires Accessibility, respects
preview privacy and skips mirrored displays. It never moves or restores windows,
changes ⌘Tab or changes the mouse actions.

## Return to the window you just left

Record **系统与快捷键 → 全局快捷键 → 切回上一窗口** (unassigned by default).
Hover an app in the Dock or a copy and choose **在原屏切换** in its preview.
Press the shortcut to return to the window you left. Press again to go back
to the selected window. Neither window moves.

Only a confirmed in-place switch between two ordinary windows starts a pair.
DockEcho needs Accessibility to verify both original windows. It keeps no
title history. Closing either window, focusing a third, switching Spaces,
enabling presentation protection or quitting clears the pair.
[Details](docs/settings.md#切回上一窗口)

## Focus another display without moving a window

Under **系统与快捷键 → 全局快捷键 → 切换焦点到相邻屏幕**, record a shortcut
for each direction you use. All four start unassigned. For example, **向右切换焦点**
looks to the right of the focused window’s display, even if the pointer is on the left.
It never moves or resizes a window or creates a move undo.

One eligible window takes focus directly. With several, the list appears on that
display. Search by title or app, use ↑/↓ and Return to choose, or press Esc to cancel.
Same titles are numbered. Only ordinary, non-minimized windows entirely on that
display in the current Space qualify. Requires Accessibility, not Screen Recording.
Preview privacy applies. No unambiguous neighbor or no eligible window means no switch.
[Details](docs/settings.md#只把焦点切到相邻屏幕)

## Move the focused window by keyboard

Record **系统与快捷键 → 全局快捷键 → 移动当前窗口** (unassigned by default).
Focus an ordinary window fully inside one display’s usable area, then press
your shortcut. **目标屏幕** defaults to **下一屏** (cycles in display order).
Choose **指针所在屏** to move it to the pointer’s display instead. If the window
is already there, it stays put. **窗口放不下时** defaults to **跳过**;
choose **必要时缩小** to allow resizing. Requires Accessibility and independent
displays. Preview privacy and cross-display undo apply.

For a specific neighbor, use **移到相邻屏幕** in the same group. Press **⌘F**
and search for **向左**, **向右**, **向上** or **向下** to record each shortcut
separately. All four start unassigned and stay on this Mac. They use the focused
window’s display, not the pointer or **目标屏幕**. For example, on a T-shaped
layout, moving right from the center goes directly to the right-hand display.
DockEcho prefers the nearest facing edge, then the longest shared span. It never
wraps around or moves on a tie, a diagonal or a corner contact. The same fit
and undo settings apply.

## Undo a move to another display

After a shortcut, preview action or click on a copy moves a window across displays, click
**撤销** on the destination display. Or open the status menu, select **撤销上次跨屏移动**
and press Return. The menu equivalent (⌥⌘Z) is not a global shortcut. In **通用 → 跨屏移动**,
choose 5, 10 (default), 20 or 30 seconds, or turn off undo.

DockEcho keeps one move in memory. It restores the same window’s original position and size
only if its frame still matches the move and the original display can still fit it. Manual
drags, tiling and activation alone do not create a record. The notice follows preview
privacy rules and shows no window title or content.
See [local checks, limitations and screenshots](.scratch/dockecho-suite/move-undo/README.md).

## Window previews (new in 1.2)
Hover an app's icon in the real Dock or a copy. By default its windows appear after 0.3 s
above the icon (beside a vertical Dock). Automatic layout switches to a list for many
windows or little space. You can adjust the delay, sort order, size and layout.
- In **窗口预览 → 显示方式 → 范围**, choose **仅本屏** to show only windows on
  the display of the Dock or copy you hovered. Spanning windows belong to the
  display with the most overlap. Unplaced windows are omitted. Privacy rules
  still apply. **全部屏幕** (default) restores all groups, local one first.
- Under **窗口预览 → 显示方式**, turn on **最小化窗口放在本组末尾** (off by default)
  to put minimized windows last on each display the next time you hover. Both
  sections keep your chosen order. Changes to a window’s minimized state don’t
  reorder an open preview. The minimize and restore buttons still dismiss it.
  Window search, the icon-click picker and keyboard selection keep their own order.
- To watch progress on macOS 14 or later, turn on **悬停放大** and then
  **低频刷新放大的预览** (off by default) under **窗口预览 → 显示方式**.
  Only the enlarged window updates, at most once per second by default or
  twice per second if selected. Move off the window to stop. The other tiles
  stay still. [Permissions and privacy](docs/settings.md#只刷新悬停放大的窗口).
- By default, click a thumbnail to bring that window to the front **on the display of the Dock you used**:
  DockEcho un-minimizes it, moves it there if it is on another display (keeping its size
  and relative position), activates its app and raises it. Option-click keeps it on its original
  display. Right-click for more window actions.
- Under **窗口预览 → 跨屏操作**, **显示跨屏窗口动作** (on by default) adds a line to
  movable windows fully within another display's usable area. The label tells you what a click does.
  The adjacent button does the other action: **在原屏切换** (focus in place) or
  **移到本屏** (move here). This works in both thumbnail and title previews.
  **单击默认动作** swaps the two, keeping your previous preference. Hiding the
  line leaves click and Option-click intact. The icon-click picker still focuses in place.
- After **填满本屏**, **在本屏左侧平铺** or **在本屏右侧平铺**, open the same window’s
  preview menu on that display again. Choose **还原平铺前大小与位置** with the arrow
  keys and Return to restore its previous size and position without activating it.
  DockEcho keeps only the last verified change in memory. You can undo it once.
  Moving, resizing or replacing the window, changing the work area or switching
  Spaces can remove the option. This is separate from
  [cross-display undo](#undo-a-move-to-another-display).
- Hover a thumbnail to show its close button. If the app asks to save first, the window is
  brought forward on that same display so the dialog can be seen.
- In **窗口预览 → 显示方式**, enable **最小化／还原按钮** (off by default) for
  thumbnails and title lists. Show the button on hover (default) or always.
  It targets one window, restoring it on its original display.
- Moving along the Dock switches previews. When you head towards the preview panel, a brief
  grace period helps avoid switching to a neighboring icon. Click elsewhere or leave both
  the icon and the preview to dismiss it.
- Toggle **显示窗口预览** in the menu. To also pause folder previews, use **预览隐私**.
  Pausing previews, excluding the Dock display or protecting a mirrored display also stops
  the local backdrop on that display. The native Dock stays visible until a fresh frame is ready.
  Excluding an app also suppresses its undo notices. Mirror detection does not cover every third-party
  sharing tool. Pausing previews alone does not hide project names, tray contents or badges.

Permissions:
- **Accessibility** (called **Device Control and Data Access** since macOS 27) (required): lists, raises, moves and closes windows, and watches the
  real Dock's icons.
- **Screen Recording** (for the thumbnails): without it, each window shows its app icon and
  title instead. On recent macOS versions the system may ask again from time to time to
  confirm this access.
- **通用 → 权限状态**, the **Permissions** menu and the assistant show the same information.

### Show titles instead of images for one app

In **预览隐私 → 按应用设置**, choose **添加应用…**. A new rule starts at
**完全排除** (no window preview). Choose **仅图标和标题** to pick a window
by title without requesting thumbnails or hover enlargements. Titles may
contain file names. **常规** removes the rule. The list is local, shared
by apps with the same bundle ID, and not part of v1 exports.

This applies to window previews only, not to a same-display backdrop or
third-party screen sharing. To stop all DockEcho screen capture, use the
global switch below.

### Use icons and titles without screen capture

In Settings, press **⌘F**, search for **不采集屏幕画面** under **预览隐私**,
then press Return and Space. Or check **只用图标和标题** on the assistant’s
Screen Recording page. Both control the same local setting (off by default,
not in v1 exports). Choosing **标题列表** alone still allows hover enlargement
and the backdrop behind a copy on the native Dock’s display.

While this is on, DockEcho stops requesting screen images and Screen Recording
access, clears existing previews and yields that display to the native Dock.
With Accessibility access, hover or click to choose a window by icon and title.
Titles can include file names. Other displays’ copies and local file previews
still work under their existing rules. Use presentation protection to hide previews.

Turn it off in **预览隐私** or uncheck the assistant option. This does not change
system permissions or request access. Saved layout, enlargement and same-display
choices apply again, subject to access. Hover again for fresh previews.

### Check permissions without requesting them

Press **⌘F** in Settings and type **权限状态**, **辅助功能** or **屏幕录制**. Press Return,
then Space on **重新检查**. The first line shows what macOS reports. The next line
shows the result of reading the Dock or of a normal preview. An inconclusive Dock
read is **未知** (unknown), even if macOS reports access. A checkmark requires both
a positive report and a successful check or preview.

Rechecking or returning to DockEcho after changing settings puts an earlier thumbnail
success in the past (**本次运行曾生成缩略图，当前未验证**). To verify it again, hover
over an app with a window and thumbnail previews enabled. The check itself never
reads other apps’ window titles, captures pixels, starts a backdrop, asks for access
or restarts DockEcho. During presentation protection it only reads system reports.
These observations are not saved or transferred.

### Permissions assistant

If macOS has not confirmed a permission at launch, the assistant explains it unless
you selected **启动时不再显示**. When **不采集屏幕画面** is on, startup skips the
Screen Recording suggestion. Open **Permissions → Permissions Assistant…** for
both pages or select a status row for one. **系统设置…** in General opens the
corresponding pane only. Use **申请…** in the menu or **申请并打开系统设置…** in the
assistant to request access. If macOS asks you to reopen DockEcho, use the separate
**退出并重新打开** button or reopen it yourself. **完成** just closes the assistant.

### If a permission is granted but DockEcho does not see it
A system report can disagree with a real operation, especially after a rebuild.
**Copy Diagnostics** is a separate, explicit check of runtime access. With capture
turned off, it reports only the local choice and system preflight for Screen Recording.

First, make sure DockEcho runs from `/Applications` (`./build.sh --install`). The other
usual cause is the signature. macOS ties these permissions to the app's signature; an
ad-hoc signature changes at every build, so System Settings still shows the old build as
allowed while the new one is refused. Either:
- sign with a stable identity: `build.sh` now picks the first code-signing identity in your
  keychain (a free "Apple Development" certificate from Xcode > Settings > Accounts > Manage
  Certificates is enough), or use `SIGN_IDENTITY="..." ./build.sh`; or
- after each rebuild, remove DockEcho from both lists with the − button (or run
  `tccutil reset Accessibility com.glazou.DockEcho` and `tccutil reset ScreenCapture com.glazou.DockEcho`),
  relaunch it and grant the permissions again.

Limits:
- Only windows of the current Space are listed (the Accessibility API does not expose others).
- Full-screen windows are raised but not moved.
- Thumbnails use ScreenCaptureKit on macOS 14+, and the older CGWindowListCreateImage
  (looked up at run time) on macOS 12.3–13.
- The window ID of an Accessibility window comes from `_AXUIElementGetWindow`, a private
  function used by most window managers.

## Pair two windows on the same display

In **窗口预览 → 双窗并排**, turn on **启用双窗并排** (off by default). Focus your
working window, hover the other window’s app icon on the same display, then
right-click its preview and choose **与当前窗口并排**. Use **所选窗口的位置** to
place the selected window on the right (default), left, top or bottom. For a vertical
stack, the menu says **与当前窗口上下排列** and shows which window goes on top.

**比例** defaults to **各占一半** (equal halves). Choose **当前窗口占约 ⅔** to
give the window you were using before opening the preview about two thirds of
the available width or height. The selected window takes the rest. This choice
stays on this Mac and does not affect single-window tiling.

Both windows must be ordinary, movable, resizable windows entirely on this display
and in the current Space. A focus change, missing window or privacy restriction can
prevent the action. If an app’s minimum size is too large, try equal halves.
On a partial failure DockEcho tries to restore its own changes
without overwriting later edits. **并排失败，未能完整恢复** means you should check
both windows. Pairing does not save a layout or create a cross-display undo item.
See [native views, readbacks and limits](.scratch/dockecho-suite/window-pair/README.md).

## Staying in sync with the main Dock
The `com.apple.dock` preferences are watched continuously (notification + a check every second):
any change made in System Settings > Desktop & Dock, or to the pinned apps of the real Dock,
is applied to every copy within about a second. Per-display overrides of size, magnification,
position and auto-hide take precedence until reset. A selected custom pin set replaces only
the system app pins and their spacers on copies, even in “show only open applications” mode.

Supported settings:
- Icon size (`tilesize`), magnification (`magnification`, `largesize`)
- Position on screen: bottom, left, right (`orientation`)
- Automatically hide and show (`autohide`, `autohide-delay`, `autohide-time-modifier`),
  with a fade in/out
- Launch animation (`launchanim`, bouncing icon)
- Indicators for running apps (`show-process-indicators`)
- Numeric badges and optional **•** badges on app icons (requires Accessibility access)
- Recent apps (`show-recents`) and "show only open applications" (`static-only`)
- Pinned apps, spacers (`spacer-tile`), folders/files (`persistent-others`), Trash

Not supported (no public API or too complex): minimized windows in the Dock, minimize effect,
stacks (fan/grid) or custom Dock tile artwork. On copies you can optionally hover a pinned
folder to browse one level by default, drop files onto apps, or share a temporary file tray across displays.

Under **文件与暂存 → 副本常用目录**, enable **在副本中显示常用目录** to add up
to 12 local folders alongside system folders. **只显示自选目录** hides system folders
on copies. Both switches start off. Re-add moved or replaced folders.

**拖到常用目录可复制文件** (off by default, local to this Mac) lets you drop
local files on a highlighted folder you added. No file tray is required.
Check the path and count, then choose **只复制** or press Esc to cancel.
Nothing is written until you confirm. Originals stay in place and existing names
are skipped. [Review individual results](docs/settings.md#拖到常用目录复制文件)

Press **⌘F** and search for **目录显示范围** to choose where a folder appears.
New and existing folders default to **全部副本** (all copies). Pick **仅：** and a
pin set to show the folder only on copies using that set. System pins and other
sets won't show it, even as a duplicate system folder. If the set is missing,
**待重选** keeps the folder hidden until the original set returns or you choose
another scope. These choices stay on this Mac. [Examples](docs/settings.md#按固定工具集显示常用目录)

To browse local subfolders without opening Finder, enable **文件与暂存 → 悬停时浏览文件夹**
and **在列表中浏览子文件夹**. Click **›** to enter, **‹** to return to the previous selection and
scroll position, or **«** to return to the pinned folder. Clicking a name still opens it.
After clicking the keyboard button, use → to enter and ← to go back. While viewing a file,
the arrows never change folders. Only the requested level is listed.
See [instructions and screenshots](.scratch/dockecho-suite/folder-navigation/README.md).

To narrow a folder preview, enable **文件与暂存 → 悬停时浏览文件夹** and
**文件列表 → 筛选本层** (both off by default). Under **筛选范围**, choose
**名称包含扩展名** (default) or **名称不含扩展名**. On a copy, hover over a local
folder, click the keyboard button, press ⌘F and type part of the name.
Spaces separate required terms. Press ↓ to select a match and ⌘Return to reveal
the original in Finder. Only this level is searched. Returning from a subfolder
restores the previous filter. Esc clears it, then closes the list.

To collect files without leaving a folder preview, turn on **悬停时浏览文件夹** and
**在副本中显示文件暂存** under **文件与暂存**, then enable **文件列表 → 显示加入暂存按钮**
(off by default). Click **＋** beside a local file, or use the keyboard button, ↑/↓
and **Control-T**. A checkmark means the shared tray holds a reference to that file.
The tray stays closed. Adding the same file again does not duplicate it. If the file
or its folder was replaced, hover afresh and choose the new original explicitly.

To compare local images or read a PDF, enable **文件与暂存 → 悬停时浏览文件夹** and **按空格预览文件**
(both off by default). Click the list’s keyboard button, select a file with ↑/↓ and press Space.
Use ↑/↓ to switch files, ←/→ to turn pages and Space or Esc to return to the same list.
Hovering alone does not claim Space. See [screenshots and local checks](.scratch/dockecho-suite/folder-files/README.md).

Drop a file or folder onto an app icon to open the original in that app. **文件与暂存 → 拖到应用图标打开**
is on by default. If you previously turned it off, it stays off.
The tray stores references in memory; dragging out only copies. The Trash is a separate move target.

With the tray enabled, turn on **空格预览** (default: off). Press Space on a local
image or PDF, use ↑/↓ to switch files and ←/→ to turn pages. For multiple selections,
**仅浏览所选** defaults to on. Space or Esc returns to the original selection.

To collect a file on a display without a copy, enable the tray and
**文件与暂存 → 文件拖放 → 按住 Shift 唤出暂存落点** (off by default, local to this Mac).
Drag a local file from Finder, hold Shift and drag into the temporary target.
Release the mouse when it says **松手加入暂存**. Only a reference enters the shared tray.
Release Shift first to dismiss the target and continue the original drag.
The gesture requires existing Accessibility and global event access. It never requests
permission. [Privacy and other drag tools](docs/settings.md#在指针旁暂存文件)

To use the clipboard, enable the tray and **文件与暂存 → 文件拖放 → 复制和粘贴文件引用**
(off by default, saved on this Mac only). Copy local files or folders in Finder,
focus the tray list and press ⌘V. Pasting twice does not duplicate entries.
Press ⌘C to replace the system clipboard with references to the selected originals.
If any selected original is missing, unreadable or replaced, the clipboard stays intact.
The receiving app controls the paste. Presentation protection blocks new transfers
but cannot recall references already copied.

To copy a selection to several folders, enable the file tray and **文件与暂存 → 多目录复制**
and choose local destinations with **添加目录…**. Select files in the tray, click **复制到…** (⇧⌘C),
check the folders and choose **确认复制**. Nothing is written before confirmation.
Each file and folder pair has its own result. Existing names are skipped, never replaced.
**取消余项** and presentation protection stop pending copies, not a system copy already
in progress. Check the destination if a write was interrupted. Originals stay in place.
See [screenshots and checks](.scratch/dockecho-suite/tray-copy/README.md).

To find a specific window during a file drag, enable **文件与暂存 → 拖动悬停唤窗** (off by default).
Pause on a running app's icon in a copy, then on a title in the list. Each pause defaults to 0.6 s.
Keep holding the file and drag into the raised window's own drop area before releasing.
The list never accepts a drop. Releasing on the icon itself still uses the separate open-on-drop option.
Only visible windows entirely on that display are eligible. This uses existing Accessibility access,
respects preview privacy and captures no pixels. See [screenshots and limits](.scratch/dockecho-suite/drag-windows/README.md).

## Notes
- Animations: each icon is a Core Animation layer driven by the display's refresh
  (CADisplayLink on macOS 14+, a 120 Hz timer on older systems), so the magnification
  stays smooth. Magnification follows the cursor with no lag and eases in and out only
  when the cursor enters or leaves.
- Trash: right-click for Open or Empty Trash. With Accessibility access, DockEcho uses Finder’s normal
  Empty Trash command and respects Finder’s warning setting. If the command is unavailable, it opens
  the Trash in Finder instead. With Accessibility access, the icon follows Finder’s Empty Trash command:
  DockEcho checks whether it is enabled at startup and during regular refreshes, without opening the menu
  or requesting Full Disk Access. If Finder is unavailable, DockEcho checks the home Trash if it can read it.
  If neither check is available, it keeps the last known icon (empty at startup).
- Window Layouts (versions 1.1 to 1.2.1) has been removed. Layouts it saved can be deleted:
  `~/Library/Application Support/DockEcho/layouts.json`.
- For login at startup, see **系统与快捷键**. On macOS 13 or newer you can request it in the
  app and approve it in System Settings if required. On macOS 12, use Users & Groups > Login Items.
