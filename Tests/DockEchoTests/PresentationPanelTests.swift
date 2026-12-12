import AppKit
import XCTest
@testable import DockEcho

@MainActor final class PresentationPanelTests: XCTestCase {
    func testNativePickerTrackingCancelsOnEntry() throws {
        _ = NSApplication.shared
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let settings = DockEchoSettings.isolated(f.defaults)
        let host = settings.isolatedHost().app
        defer { host.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
        let status = host.startCommands()
        let picker = TrackingMenu(title: "机密组-731")
        let start = NSMenu.didBeginTrackingNotification
        NotificationCenter.default.post(name: start, object: picker)
        settings.privacy.presentationProtected = true
        XCTAssertEqual(picker.cancellations, 1)
        NotificationCenter.default.post(name: NSMenu.didEndTrackingNotification, object: picker)
        settings.privacy.presentationProtected = false
        settings.privacy.presentationProtected = true
        XCTAssertEqual(picker.cancellations, 1)
        XCTAssertEqual(status.item(withTitle: "演示保护")?.state, .on)
    }

    func testStatusCommandHidesEveryPanelAndDoesNotRestoreOldContent() throws {
        _ = NSApplication.shared
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let defaults = f.defaults
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let id = ScreenGeometry.displayID(screen)
        let keys = DockEchoShortcuts(defaults: defaults, registrar: f.registrar, notifications: f.center) { id }
        for key in [FileTrayConstants.enabledKey, LaunchGroupDefaults.enabledKey, ToolPreferences.enabledKey,
                    WindowPinDefaults.enabled, WindowSearchDefaults.enabled] { defaults.set(true, forKey: key) }
        let settings = DockEchoSettings.isolated(defaults, shortcuts: keys)
        let panels = settings.controller.panels
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("讲稿-731-\(UUID()).txt")
        let bytes = Data("原件-731".utf8)
        try bytes.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let tray = OffscreenTray(store: FileTrayStore(), defaults: defaults)
        defer { tray.close() }
        XCTAssertTrue(tray.tray.store.add([file]))
        panels.fileTray = tray
        var tools = [NSPanel](), groups = [NSPanel]()
        panels.tools = ToolPanel(defaults: defaults, viewport: { _ in screen.visibleFrame }) { tools.append($0) }
        let fixtures = ToolApplications()
        defer { fixtures.clean() }
        var replies = [(URL?, String?, Error?) -> Void]()
        let store = LaunchGroupStore(defaults: defaults) { _, _, _, reply in replies.append(reply) }
        panels.launchGroups = store
        panels.launchPanel = LaunchGroupPanel(store: store) { groups.append($0) }
        store.create()
        let group = try XCTUnwrap(store.selected?.id)
        XCTAssertTrue(store.rename(group, to: "机密组-731"))
        let editor = try fixtures.make("编辑器-731")
        try store.add(LaunchTarget(.file, url: file, openWith: editor), to: group)
        let host = AppDelegate(settings: settings, notifications: f.center, permissionState: { (false, false) })
        defer { host.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
        let menu = host.startCommands()
        let toggle = try XCTUnwrap(menu.item(withTitle: "演示保护"))
        XCTAssertEqual(toggle.state, .off)
        XCTAssertTrue(toggle.isEnabled && !toggle.isHidden)
        XCTAssertTrue(f.registrar.callbacks.isEmpty)
        func press(_ title: String) throws {
            let item = try XCTUnwrap(menu.item(withTitle: title))
            menu.performActionForItem(at: menu.index(of: item))
        }
        let privateTitles = [FileTrayConstants.menuTitle, LaunchGroupDefaults.menuTitle, ToolLayout.menuTitle,
                             WindowPinDefaults.menuTitle, WindowSearchDefaults.menuTitle, "Copy Diagnostics"]
        for title in privateTitles { XCTAssertEqual(menu.item(withTitle: title)?.isHidden, false) }
        keys.beginRecording(.openFileTray)
        keys.finishRecording(f.first)
        let staleKey = try XCTUnwrap(f.registrar.callbacks[f.first])
        try press(FileTrayConstants.menuTitle)
        try press(LaunchGroupDefaults.menuTitle)
        try press(ToolLayout.menuTitle)
        let initialGroup = try XCTUnwrap(groups.last)
        let ui = LaunchGroupUI(window: initialGroup)
        ui.settle()
        XCTAssertEqual(ui.controls(NSPopUpButton.self).first?.titleOfSelectedItem, "机密组-731")
        XCTAssertTrue(ui.controls(NSButton.self).contains { $0.accessibilityLabel() == "单独打开 " + file.path })
        try ui.click("打开这组")
        XCTAssertEqual(replies.count, 1)
        let initialTools = try XCTUnwrap(tools.last)
        XCTAssertNotNil(initialTools.contentView)
        let table = tray.tray.table
        XCTAssertEqual(table.numberOfRows, 1)
        XCTAssertEqual(tray.tray.tableView(table, viewFor: nil, row: 0)?.toolTip, file.path)
        func saved() -> NSDictionary {
            var values = defaults.persistentDomain(forName: f.suite) ?? [:]
            values.removeValue(forKey: PreviewPrivacyKeys.presentation)
            return values as NSDictionary
        }
        let original = saved()
        try press(toggle.title)
        XCTAssertEqual(toggle.state, .on)
        XCTAssertTrue(settings.privacy.presentationProtected)
        XCTAssertNil(initialGroup.contentView)
        XCTAssertNil(initialTools.contentView)
        XCTAssertTrue(tray.tray.isHidden)
        XCTAssertEqual(table.numberOfRows, 0)
        XCTAssertNil(tray.tray.tableView(table, viewFor: nil, row: 0))
        XCTAssertNil(tray.tray.tableView(table, pasteboardWriterForRow: 0))
        XCTAssertNil(f.registrar.callbacks[f.first])
        for title in privateTitles { XCTAssertEqual(menu.item(withTitle: title)?.isHidden, true) }
        staleKey()
        tray.show(on: screen)
        panels.launchPanel.show(on: screen)
        panels.tools.show(on: screen)
        store.delete(group)
        store.open(.checked, in: group)
        tray.tray.clearButton.performClick(nil)
        XCTAssertEqual(replies.count, 1)
        XCTAssertEqual(saved(), original)
        settings.privacy.presentationProtected = false
        replies[0](editor, "example.synthetic", nil)
        staleKey()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(toggle.state, .off)
        for title in privateTitles { XCTAssertEqual(menu.item(withTitle: title)?.isHidden, false) }
        XCTAssertTrue(store.status.isEmpty)
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(tools.count, 1)
        XCTAssertEqual(tray.presentations, 1)
        XCTAssertTrue(tray.tray.isHidden)
        XCTAssertEqual(table.numberOfRows, 0)
        XCTAssertEqual(saved(), original)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        try XCTUnwrap(f.registrar.callbacks[f.first])()
        XCTAssertEqual(tray.presentations, 2)
        XCTAssertEqual(table.numberOfRows, 1)
        XCTAssertEqual(tray.tray.tableView(table, viewFor: nil, row: 0)?.toolTip, file.path)
        try press(LaunchGroupDefaults.menuTitle)
        try press(ToolLayout.menuTitle)
        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(tools.count, 2)
        XCTAssertFalse(groups.last === initialGroup || tools.last === initialTools)
        XCTAssertEqual(store.selected?.name, "机密组-731")
        XCTAssertEqual(replies.count, 1)
        XCTAssertTrue((groups + tools + [tray]).allSatisfy { !$0.isVisible })
        panels.tools.close()
    }

    func testPinnedAliasAcrossDisplaysSurvivesButNeverReappearsByItself() throws {
        let h = try PinHost()
        defer { h.stop() }
        try h.save(1, name: "跨屏别名-731")
        let controller = h.controller
        controller.show(on: h.screen)
        let original = try h.loaded()
        XCTAssertEqual(original.rows.map(\.result.window.title), ["跨屏别名-731"])
        XCTAssertEqual(original.rows.map(\.result.source), ["remote"])
        h.privacy.presentationProtected = true
        XCTAssertNil(controller.panel)
        XCTAssertTrue(original.rows.isEmpty)
        h.windows.beforeRead = { XCTFail("read under protection") }
        controller.show(on: h.screen, edit: h.windows.pin(1))
        XCTAssertNil(controller.panel)
        h.privacy.presentationProtected = false
        XCTAssertNil(controller.panel)
        h.windows.beforeRead = nil
        controller.show(on: h.screen)
        XCTAssertEqual(try h.loaded().rows.map(\.result.window.title), ["跨屏别名-731"])
        XCTAssertTrue(h.focused.isEmpty)
    }
}

/// Exercise the application's tracking notification and cancellation path without showing a menu.
private final class TrackingMenu: NSMenu {
    var cancellations = 0
    override func cancelTrackingWithoutAnimation() { cancellations += 1 }
}
