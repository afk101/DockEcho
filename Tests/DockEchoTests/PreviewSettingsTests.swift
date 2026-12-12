import SwiftUI
import XCTest
@testable import DockEcho

final class PreviewSettingsTests: XCTestCase {
    @MainActor func testNativeControlsChangeTheControllerAndPersistWithoutInstallingAnApp() throws {
        _ = NSApplication.shared
        let suite = "DockEcho.PreviewControls." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let controller = PreviewController(defaults: defaults)
        let view = NSHostingView(rootView: PreviewSettingsPage(preferences: controller.preferences).frame(width: 340))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: view.fittingSize), styleMask: .borderless,
                              backing: .buffered, defer: false)
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        let controls = descendants(view)
        let switches = controls.compactMap { $0 as? NSSwitch }
        let pickers = controls.compactMap { $0 as? NSPopUpButton }
        XCTAssertEqual(switches.count, 6)
        XCTAssertEqual(pickers.count, 4)
        XCTAssertFalse(defaults.windowPinsEnabled)
        XCTAssertTrue(defaults.windowPinsOnCopies)
        XCTAssertFalse(try XCTUnwrap(switches.last).isEnabled)
        for (index, choice) in [(0, 3), (2, 2), (3, 1), (1, 2)] {
            let menu = try XCTUnwrap(pickers[index].menu)
            XCTAssertTrue(try XCTUnwrap(menu.item(at: choice)).isEnabled)
            menu.performActionForItem(at: choice)
        }
        for control in switches.prefix(4).dropFirst() { control.performClick(nil) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertFalse(pickers[2].isEnabled, "The list has no thumbnails to resize")
        let reopened = PreviewPreferences(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        XCTAssertEqual(reopened.delay, 0.5)
        XCTAssertEqual(reopened.size, .large)
        XCTAssertEqual(reopened.sort, .title)
        XCTAssertEqual(reopened.mode, .list)
        XCTAssertTrue(reopened.skipSingle && reopened.magnify && reopened.originalFirst)
        XCTAssertFalse(controller.preferences.shouldShow(windowCount: 1))
        XCTAssertTrue(controller.preferences.useOriginalDisplay(option: false))
        try XCTUnwrap(switches.first).performClick(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertFalse(controller.isEnabled)
        XCTAssertFalse(PreviewPreferences(defaults: defaults).enabled)
    }

    @MainActor func testSettingsWrapWithTheCurrentSelectionAtNarrowWidth() throws {
        _ = NSApplication.shared
        let suite = "DockEcho.PreviewSettingsPage." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = PreviewPreferences(defaults: defaults)
        preferences.mode = .list
        preferences.originalFirst = true
        func size(_ width: CGFloat) -> NSSize {
            NSHostingView(rootView: PreviewSettingsPage(preferences: preferences).frame(width: width)).fittingSize
        }
        let narrow = size(340), wide = size(560)
        XCTAssertEqual(narrow.width, 340)
        XCTAssertGreaterThan(narrow.height, wide.height)
        XCTAssertGreaterThan(wide.height, 300)
    }
}
