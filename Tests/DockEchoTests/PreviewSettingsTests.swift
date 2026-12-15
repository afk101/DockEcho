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
        XCTAssertEqual(switches.count, 9)
        XCTAssertEqual(pickers.count, 6)
        guard switches.count == 9, pickers.count == 6 else { return }
        XCTAssertFalse(defaults.windowPinsEnabled)
        XCTAssertTrue(defaults.windowPinsOnCopies)
        XCTAssertFalse(switches[7].isEnabled, "副本上的图钉仍从属于固定窗口")
        let refresh = switches[4], crossDisplay = switches[5]
        XCTAssertFalse(refresh.isEnabled, "刷新依赖悬停放大")
        XCTAssertEqual(refresh.state, .off)
        let minimizedLast = switches[2]
        XCTAssertEqual(minimizedLast.state, .off)
        XCTAssertTrue(minimizedLast.isEnabled, "排序不依赖最小化按钮")
        XCTAssertNil(defaults.object(forKey: "windowPreviewMinimizedLast"))
        let minimize = try XCTUnwrap(controls.compactMap { $0 as? NSButton }.first { $0.title == "最小化／还原按钮" })
        let visibility = pickers[4]
        XCTAssertEqual(minimize.accessibilityLabel(), "最小化／还原按钮")
        XCTAssertEqual(minimize.state, .off)
        XCTAssertFalse(visibility.isEnabled)
        XCTAssertEqual(visibility.titleOfSelectedItem, "悬停显示")
        minimize.performClick(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertTrue(visibility.isEnabled)
        XCTAssertTrue(controller.preferences.minimizeEnabled)
        XCTAssertEqual(controller.preferences.minimizeVisibility, .hover)
        let choices = try XCTUnwrap(visibility.menu)
        let always = try XCTUnwrap(choices.item(withTitle: "常显"))
        choices.performActionForItem(at: choices.index(of: always))
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(visibility.titleOfSelectedItem, "常显")
        let pair = try XCTUnwrap(switches.last)
        let side = try XCTUnwrap(pickers.last)
        let ratio = try XCTUnwrap(controls.compactMap { $0 as? NSSegmentedControl }.first {
            $0.label(forSegment: 0) == "各占一半"
        })
        XCTAssertFalse(ratio.isEnabled)
        XCTAssertFalse(controller.preferences.pairEnabled)
        XCTAssertFalse(side.isEnabled)
        XCTAssertEqual(side.titleOfSelectedItem, "右侧")
        pair.performClick(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertTrue(side.isEnabled)
        let directions = try XCTUnwrap(side.menu)
        XCTAssertEqual(directions.items.map(\.title), ["左侧", "右侧", "上半", "下半"])
        for (title, value) in [("左侧", PairSide.left), ("右侧", .right), ("上半", .top), ("下半", .bottom), ("左侧", .left)] {
            let item = try XCTUnwrap(directions.item(withTitle: title))
            directions.performActionForItem(at: directions.index(of: item))
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            XCTAssertEqual(side.titleOfSelectedItem, title)
            XCTAssertEqual(controller.preferences.pairSide, value)
            XCTAssertEqual(PreviewPreferences(defaults: defaults).pairSide, value)
        }
        XCTAssertTrue(ratio.isEnabled)
        ratio.selectedSegment = 1
        XCTAssertTrue(ratio.sendAction(ratio.action, to: ratio.target))
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(side.itemTitles, ["左侧", "右侧", "上方", "下方"])
        pair.performClick(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertFalse(side.isEnabled || ratio.isEnabled)
        for (index, choice) in [(0, 3), (2, 2), (3, 1), (1, 2)] {
            let menu = try XCTUnwrap(pickers[index].menu)
            XCTAssertTrue(try XCTUnwrap(menu.item(at: choice)).isEnabled)
            menu.performActionForItem(at: choice)
        }
        let action = try XCTUnwrap(controls.compactMap { $0 as? NSSegmentedControl }.first {
            $0.label(forSegment: 0) == "移到本屏"
        })
        XCTAssertEqual(action.label(forSegment: 1), "在原屏切换")
        XCTAssertEqual(action.selectedSegment, 0)
        XCTAssertEqual(crossDisplay.state, .on)
        for control in [switches[1], minimizedLast, switches[3], crossDisplay] { control.performClick(nil) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertTrue(refresh.isEnabled)
        XCTAssertFalse(controller.preferences.refreshZoom)
        XCTAssertTrue(action.isEnabled, "隐藏动作后，仍能更改单击偏好")
        action.selectedSegment = 1
        XCTAssertTrue(action.sendAction(action.action, to: action.target))
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertFalse(pickers[2].isEnabled, "The list has no thumbnails to resize")
        let reopened = PreviewPreferences(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        XCTAssertTrue(reopened.minimizeEnabled)
        XCTAssertEqual(reopened.minimizeVisibility, .always)
        XCTAssertFalse(reopened.pairEnabled)
        XCTAssertEqual(reopened.pairSide, .left)
        XCTAssertEqual(reopened.pairRatio, .currentTwoThirds)
        XCTAssertEqual(reopened.delay, 0.5)
        XCTAssertEqual(reopened.size, .large)
        XCTAssertEqual(reopened.sort, .title)
        XCTAssertTrue(reopened.minimizedLast)
        XCTAssertEqual(defaults.object(forKey: "windowPreviewMinimizedLast") as? Bool, true)
        XCTAssertEqual(reopened.mode, .list)
        XCTAssertFalse(reopened.showCrossDisplayActions)
        XCTAssertTrue(reopened.skipSingle && reopened.magnify && reopened.originalFirst)
        XCTAssertEqual(defaults.object(forKey: "windowPreviewOriginalFirst") as? Bool, true)
        XCTAssertEqual(defaults.object(forKey: "windowPreviewShowCrossDisplayActions") as? Bool, false)
        XCTAssertFalse(controller.preferences.shouldShow(windowCount: 1))
        XCTAssertTrue(controller.preferences.useOriginalDisplay(option: false))
        try XCTUnwrap(switches.first).performClick(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertFalse(controller.isEnabled)
        XCTAssertFalse(minimize.isEnabled)
        XCTAssertFalse(visibility.isEnabled)
        XCTAssertFalse(action.isEnabled || crossDisplay.isEnabled || minimizedLast.isEnabled || refresh.isEnabled)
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
        preferences.pairEnabled = true
        let narrow = size(320), wide = size(560)
        XCTAssertEqual(narrow.width, 320)
        XCTAssertGreaterThan(narrow.height, wide.height)
        XCTAssertGreaterThan(wide.height, 300)
        for ratio in PairRatio.allCases {
            preferences.pairRatio = ratio
            for side in PairSide.allCases {
                preferences.pairSide = side
                XCTAssertEqual(size(320), narrow)
                XCTAssertEqual(size(560), wide)
            }
        }
    }
}
