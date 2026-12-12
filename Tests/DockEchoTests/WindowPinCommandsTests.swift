import AppKit
import Carbon.HIToolbox
import XCTest
@testable import DockEcho

@MainActor
final class WindowPinCommandsTests: XCTestCase {
    func testCopiesAndStatusShareLiveListEvenWithoutALocalRunningIcon() throws {
        let host = try PinHost()
        defer { host.stop() }
        let defaults = host.defaults
        defaults.set(false, forKey: WindowPinDefaults.enabled)
        let dock = SampleDock(id: ScreenGeometry.displayID(host.screen))
        var copy: DockWindow?
        let controller = DockController(realDock: dock, defaults: defaults, cover: dock, privacy: host.privacy) {
            if $0.displayID == dock.dockDisplay { copy = $0 }
        }
        let settings = DockEchoSettings.isolated(defaults, privacy: host.privacy, controller: controller)
        let delegate = AppDelegate(settings: settings, notifications: NotificationCenter(), windowPins: host.controller,
                                   permissionState: { (true, false) })
        defer { delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
        let menu = delegate.startCommands()
        let command = try XCTUnwrap(menu.item(withTitle: WindowPinDefaults.menuTitle))
        XCTAssertTrue(command.isHidden)
        controller.includePrimaryScreen = true
        dock.ready(true)
        let window = try XCTUnwrap(copy)
        let trash = DockItem(id: "trash", url: Bundle.main.bundleURL, name: "废纸篓", isRunning: false, kind: .trash)
        let app = DockItem(id: host.windows.app.bundleID, url: Bundle.main.bundleURL, name: "编辑器", isRunning: true,
                           kind: .app, runningOnly: true)
        controller.applyDockSnapshot(DockSettings(), items: [app, trash])
        XCTAssertEqual(window.items, [app, trash])
        settings.previews.windowPinsEnabled = true
        XCTAssertFalse(command.isHidden)
        settings.previews.windowPinsOnCopies = false
        XCTAssertEqual(window.items, [app, trash])
        settings.previews.windowPinsOnCopies = true
        defaults.set(true, forKey: FileTrayConstants.enabledKey)
        XCTAssertEqual(window.items.map(\.kind), [.app, .windowPins, .fileTray, .trash])
        let pin = try XCTUnwrap(window.items.first { $0.kind == .windowPins })
        XCTAssertTrue(pin.isTile)
        XCTAssertFalse(pin.runningOnly)
        XCTAssertNotNil(IconCache.raster(for: pin, points: 64, scale: 2, badge: nil))
        try host.save(0, name: "别屏编辑器")
        let sample = DockWindowCounts.counts(in: [RunningSample.row(20)], owners: [1: app.id],
                                             displays: [RunningSample.left, RunningSample.right])
        let items = window.items
        let left = DockModel.contents(items, on: RunningSample.left.key, mode: .local, sample: sample)
        let right = DockModel.contents(items, on: RunningSample.right.key, mode: .local, sample: sample)
        XCTAssertEqual(left.items, [pin] + items.suffix(2))
        XCTAssertEqual(right.items, items)
        XCTAssertEqual(DockModel.contents(items, on: RunningSample.left.key, mode: .mirror, sample: sample).items, items)
        let root = try XCTUnwrap(window.contentView as? DockRootView)
        window.update(items: left.items, settings: DockSettings(), on: host.screen)
        root.layoutSubtreeIfNeeded()
        let icons = root.icons
        let step = icons.metrics.base + icons.metrics.spacing
        let location = icons.convert(NSPoint(x: icons.bounds.midX - step, y: icons.metrics.base / 2), to: nil)
        func event(_ kind: NSEvent.EventType) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: kind, location: location, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
        }
        let rightClick = try XCTUnwrap(icons.menu(for: event(.rightMouseDown)))
        guard rightClick.items.map(\.title) == [WindowPinDefaults.menuTitle] else {
            return XCTFail("Do not click a different tile")
        }
        icons.mouseDown(with: try event(.leftMouseDown))
        icons.mouseUp(with: try event(.leftMouseUp))
        let list = try host.loaded()
        XCTAssertEqual(list.rows.first?.result.screenLabel, "屏幕 2")
        XCTAssertEqual(list.rows.first?.result.window.title, "别屏编辑器")
        try list.press(kVK_Return)
        host.wait { host.focused.count == 1 }
        XCTAssertTrue(CFEqual(try XCTUnwrap(host.focused.first).element, host.windows.elements[0]))
        settings.previews.windowPinsOnCopies = false
        rightClick.performActionForItem(at: 0)
        XCTAssertNil(host.controller.panel)
        XCTAssertFalse(command.isHidden)
        controller.copiesHidden = true
        menu.performActionForItem(at: menu.index(of: command))
        let statusList = try host.loaded()
        XCTAssertEqual(statusList.rows.first?.result.window.title, "别屏编辑器")
        XCTAssertFalse(window.isVisible || statusList.isVisible)
        XCTAssertFalse(menu.items.contains { $0.title.contains("别屏编辑器") })
        settings.previews.windowPinsEnabled = false
        XCTAssertTrue(command.isHidden)
        XCTAssertNil(host.controller.panel)
        XCTAssertTrue(host.controller.pins.entries.isEmpty)
    }
}
