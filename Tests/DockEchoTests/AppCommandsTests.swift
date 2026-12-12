import AppKit
import XCTest
@testable import DockEcho

/// Production menu, action targets and notifications. No status bar item, real
/// hotkeys, app monitoring, login item, permission checks or foreground windows.
final class AppCommandsTests: XCTestCase {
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
        var trays = [CGDirectDisplayID?]()
        let panel = OffscreenTray(store: FileTrayStore(), defaults: defaults)
        defer { panel.close() }
        let delegate = AppDelegate(settings: settings, notifications: f.center, tools: tools,
                                   showTray: {
                                       trays.append($0.map(ScreenGeometry.displayID))
                                       panel.show(on: $0)
                                   },
                                   permissionState: { (false, false) })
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
        XCTAssertEqual(trays.count, 1)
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
        XCTAssertEqual(trays.count, 1)
        f.display = id
        open()
        XCTAssertEqual(trays.count, 2)
        XCTAssertEqual(try XCTUnwrap(trays.last), id)
        XCTAssertTrue(screen.visibleFrame.contains(panel.frame))
        XCTAssertFalse(panel.isVisible)
        defaults.set(false, forKey: FileTrayConstants.enabledKey)
        defaults.set(false, forKey: ToolPreferences.enabledKey)
        XCTAssertTrue(tray.isHidden && tool.isHidden)
        open()
        try click(tray)
        try click(tool)
        XCTAssertNil(f.registrar.callbacks[f.second])
        XCTAssertEqual(trays.count, 2)
        XCTAssertEqual(presented.count, 1)
        XCTAssertEqual(panel.presentations, 2)
        delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
        XCTAssertTrue(f.registrar.callbacks.isEmpty)
        f.center.post(name: .dockEchoToggleCopiesRequested, object: nil)
        XCTAssertFalse(settings.controller.copiesHidden)
    }
}
