import AppKit
import Combine
import XCTest
@testable import DockEcho

/// Production menu, action targets and notifications. No status bar item, real
/// hotkeys, app monitoring, login item, permission checks or foreground windows.
final class AppCommandsTests: XCTestCase {
    @MainActor func testDefaultSingleScreenOffersCopyStatusWithoutStartingACopy() throws {
        _ = NSApplication.shared
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let dock = SampleDock(id: ScreenGeometry.displayID(screen))
        let host = DockController(realDock: dock, defaults: f.defaults, cover: dock) { _ in XCTFail("unexpected copy") }
        host.connectedScreens = { [screen] }
        host.applyDockSnapshot(DockSettings(), items: [DockPreviewSample.front])
        let settings = DockEchoSettings.isolated(f.defaults, controller: host)
        let app = AppDelegate(settings: settings, notifications: f.center, permissionState: { (false, false) })
        defer { app.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
        let before = f.defaults.persistentDomain(forName: f.suite) as NSDictionary?
        let menu = app.startCommands()
        app.menuNeedsUpdate(menu)
        XCTAssertFalse(host.includePrimaryScreen)
        XCTAssertNil(dock.requested)
        XCTAssertTrue(host.reservations().isEmpty)
        XCTAssertEqual(f.defaults.persistentDomain(forName: f.suite) as NSDictionary?, before)
        let status = try XCTUnwrap(menu.item(withTitle: "查看副本状态…"))
        XCTAssertFalse(status.isHidden)
        status.isHidden = true // 上次打开菜单时有可见副本。
        NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: menu)
        app.menuNeedsUpdate(menu)
        XCTAssertFalse(status.isHidden)
        NotificationCenter.default.post(name: NSMenu.didEndTrackingNotification, object: menu)
        for query in ["副本状态", "看不到副本"] {
            XCTAssertEqual(SettingsSearchIndex.results(for: query).map(\.key), ["copy-status"])
        }
    }

    @MainActor func testOnlyCurrentPresentationShortcutCanEnableOnceWithoutAPointerDisplay() throws {
        _ = NSApplication.shared
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let keys = DockEchoShortcuts(defaults: f.defaults, registrar: f.registrar, notifications: f.center) {
            XCTFail("Presentation protection applies to every display")
            return nil
        }
        let settings = DockEchoSettings.isolated(f.defaults, shortcuts: keys)
        let app = AppDelegate(settings: settings, notifications: f.center)
        defer { app.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
        let menu = app.startCommands()
        XCTAssertTrue(app.startCommands() === menu)
        let item = try XCTUnwrap(menu.item(withTitle: "演示保护"))
        let action = ShortcutAction.enablePresentationProtection
        XCTAssertTrue(f.registrar.callbacks.isEmpty)
        keys.beginRecording(action)
        keys.finishRecording(f.second)
        let press = try XCTUnwrap(f.registrar.callbacks[f.second])
        f.center.post(name: .dockEchoEnablePresentationRequested, object: UUID())
        XCTAssertFalse(settings.privacy.presentationProtected)

        var requests = [Notification](), transitions = [Bool]()
        let events = f.center.publisher(for: .dockEchoEnablePresentationRequested).sink { requests.append($0) }
        let changes = settings.privacy.presentationChanged.sink { transitions.append($0) }
        defer { events.cancel(); changes.cancel() }
        for _ in 0..<10 { press() }
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(transitions, [true])
        XCTAssertEqual(item.state, .on)
        let stale = try XCTUnwrap(requests.first)
        menu.performActionForItem(at: menu.index(of: item))
        XCTAssertEqual(item.state, .off)
        keys.setEnabled(false, for: action)
        keys.setEnabled(true, for: action)
        press()
        f.center.post(stale)
        XCTAssertEqual(transitions, [true, false])
        let current = try XCTUnwrap(f.registrar.callbacks[f.second])
        keys.delete(action)
        current()
        XCTAssertFalse(settings.privacy.presentationProtected)
    }

    @MainActor func testCopyMenusShareTheHostPanelsAfterCopyRecreation() throws {
        _ = NSApplication.shared
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let defaults = f.defaults
        defaults.set(true, forKey: FileTrayConstants.enabledKey)
        defaults.set(true, forKey: ToolPreferences.enabledKey)
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let dock = SampleDock(id: ScreenGeometry.displayID(screen))
        var copy: DockWindow?
        let host = DockController(realDock: dock, defaults: defaults, cover: dock) {
            if $0.displayID == dock.dockDisplay { copy = $0 }
        }
        let tray = OffscreenTray(store: FileTrayStore(), defaults: defaults)
        var displayed = [NSPanel]()
        let tools = ToolPanel(defaults: defaults, viewport: { _ in screen.visibleFrame }) { displayed.append($0) }
        host.panels.fileTray = tray
        host.panels.tools = tools
        let delegate = AppDelegate(settings: .isolated(defaults, controller: host), notifications: f.center,
                                   permissionState: { (false, false) })
        defer {
            delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
            tray.close()
            tools.close()
        }
        let status = delegate.startCommands()
        host.includePrimaryScreen = true
        dock.ready(true)
        let window = try XCTUnwrap(copy)
        let root = try XCTUnwrap(window.contentView as? DockRootView)
        let icons = root.icons
        XCTAssertTrue(icons.fileTray === tray && icons.toolPanel === tools)
        let finder = DockItem(id: TrashMenuConstants.finderID, url: TrashMenuConstants.finderURL,
                              name: "访达", isRunning: true, kind: .app)
        func click(_ menu: NSMenu, _ title: String) throws {
            let entry = try XCTUnwrap(menu.item(withTitle: title))
            XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(entry.action), to: entry.target, from: entry))
        }
        for (item, title) in [(finder, ToolLayout.menuTitle),
                              (try XCTUnwrap(DockModel.fileTrayItem(defaults: defaults)), FileTrayConstants.menuTitle)] {
            window.update(items: [item], settings: DockSettings(), on: screen)
            root.layoutSubtreeIfNeeded()
            let location = icons.convert(NSPoint(x: icons.bounds.midX, y: icons.metrics.base / 2), to: nil)
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: location,
                modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                eventNumber: 1, clickCount: 1, pressure: 0))
            try click(try XCTUnwrap(icons.menu(for: event)), title)
            try click(status, title)
        }
        XCTAssertEqual(tray.presentations, 2)
        XCTAssertEqual(displayed.count, 2)
        XCTAssertTrue(try XCTUnwrap(displayed.first) === displayed.last)
        dock.ready(false)
        dock.ready(true)
        let next = try XCTUnwrap(copy)
        XCTAssertFalse(next === window)
        let nextIcons = try XCTUnwrap((next.contentView as? DockRootView)?.icons)
        XCTAssertTrue(nextIcons.fileTray === tray && nextIcons.toolPanel === tools)
        XCTAssertFalse(tray.isVisible || window.isVisible || next.isVisible)
    }

    @MainActor func testStatusMenuAndShortcutReceiversUseTheSameLiveOptions() throws {
        _ = NSApplication.shared
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let defaults = f.defaults
        let keys = DockEchoShortcuts(defaults: defaults, registrar: f.registrar, notifications: f.center) { f.display }
        let settings = DockEchoSettings.isolated(defaults, shortcuts: keys)
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let id = ScreenGeometry.displayID(screen)
        var presented = [NSPanel]()
        let tools = ToolPanel(defaults: defaults, viewport: { _ in screen.visibleFrame }) { presented.append($0) }
        defer { tools.close() }
        let panel = OffscreenTray(store: FileTrayStore(), defaults: defaults)
        defer { panel.close() }
        settings.controller.panels.tools = tools
        settings.controller.panels.fileTray = panel
        let delegate = AppDelegate(settings: settings, notifications: f.center, permissionState: { (false, false) })
        let menu = delegate.startCommands()
        let count = menu.items.count
        XCTAssertTrue(delegate.startCommands() === menu)
        XCTAssertEqual(menu.items.count, count)
        delegate.menuNeedsUpdate(menu)
        func click(_ item: NSMenuItem) throws {
            XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item))
        }
        let choices: [GeneralPreference] = [.includePrimaryScreen, .openOnClickedDisplay,
                                            .keepWindowsClearOfDock, .showWindowPreviews]
        var previewChanges = [Bool]()
        settings.previews.onEnabledChange = { previewChanges.append($0) }
        for option in choices {
            let item = try XCTUnwrap(menu.item(withTitle: option.title))
            XCTAssertEqual(item.state, option.defaultValue ? .on : .off)
            try click(item)
            XCTAssertEqual(option.value(in: defaults), !option.defaultValue)
            XCTAssertEqual(item.state, option.defaultValue ? .off : .on)
        }
        XCTAssertEqual(previewChanges, [false])
        XCTAssertTrue(settings.controller.includePrimaryScreen)
        settings.previews.enabled = true
        XCTAssertEqual(previewChanges, [false, true])
        XCTAssertEqual(menu.item(withTitle: GeneralPreference.showWindowPreviews.title)?.state, .on)
        let tray = try XCTUnwrap(menu.item(withTitle: FileTrayConstants.menuTitle))
        let tool = try XCTUnwrap(menu.item(withTitle: ToolLayout.menuTitle))
        XCTAssertTrue(tray.isHidden && tool.isHidden)
        XCTAssertTrue(f.registrar.callbacks.isEmpty)
        defaults.set(true, forKey: FileTrayConstants.enabledKey)
        defaults.set(true, forKey: ToolPreferences.enabledKey)
        XCTAssertFalse(tray.isHidden || tool.isHidden)
        try click(tray)
        try click(tool)
        XCTAssertEqual(panel.screens.count, 1)
        XCTAssertEqual(presented.count, 1)
        XCTAssertFalse(try XCTUnwrap(presented.first).isVisible)

        keys.refreshFileTray()
        keys.beginRecording(.toggleCopies)
        keys.finishRecording(f.first)
        keys.beginRecording(.openFileTray)
        keys.finishRecording(f.second)
        let toggle = try XCTUnwrap(f.registrar.callbacks[f.first])
        let open = try XCTUnwrap(f.registrar.callbacks[f.second])
        toggle()
        XCTAssertTrue(settings.controller.copiesHidden)
        toggle()
        XCTAssertFalse(settings.controller.copiesHidden)
        f.display = nil
        open()
        f.display = CGDirectDisplayID.max
        open()
        XCTAssertEqual(panel.screens.count, 1)
        f.display = id
        open()
        XCTAssertEqual(panel.screens.count, 2)
        XCTAssertEqual(try XCTUnwrap(panel.screens.last), id)
        XCTAssertTrue(screen.visibleFrame.contains(panel.frame))
        XCTAssertFalse(panel.isVisible)
        defaults.set(false, forKey: FileTrayConstants.enabledKey)
        defaults.set(false, forKey: ToolPreferences.enabledKey)
        XCTAssertTrue(tray.isHidden && tool.isHidden)
        open()
        try click(tray)
        try click(tool)
        XCTAssertNil(f.registrar.callbacks[f.second])
        XCTAssertEqual(panel.screens.count, 2)
        XCTAssertEqual(presented.count, 1)
        XCTAssertEqual(panel.presentations, 2)
        delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
        XCTAssertTrue(f.registrar.callbacks.isEmpty)
        f.center.post(name: .dockEchoToggleCopiesRequested, object: nil)
        XCTAssertFalse(settings.controller.copiesHidden)
    }
}
