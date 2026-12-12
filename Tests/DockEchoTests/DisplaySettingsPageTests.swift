import SwiftUI
import XCTest
@testable import DockEcho

final class DisplaySettingsPageTests: XCTestCase {
    private let a = DisplayChoice(id: "UUID-A", name: "Studio Display",
                                  frame: NSRect(x: 0, y: 0, width: 1920, height: 1080))
    private let b = DisplayChoice(id: "UUID-B", name: "Studio Display",
                                  frame: NSRect(x: 1920, y: 0, width: 1920, height: 1080))

    @MainActor func testNamesAndPositionsAreNotPreferenceKeys() throws {
        let name = "DockEcho.DisplaySettingsModel." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let model = DisplaySettingsModel(defaults: defaults, displays: [a, b])
        XCTAssertNotEqual(a.label(in: model.displays), b.label(in: model.displays))
        let first = model.edit(a)
        first.orientation.wrappedValue = .left
        first.tileSize.wrappedValue = 32
        first.runningItems.wrappedValue = .local
        first.isEnabled.wrappedValue = false
        model.select(b)
        let second = model.edit(b)
        second.autohide.wrappedValue = true
        second.orientation.wrappedValue = .right
        second.tileSize.wrappedValue = 72
        let moved = DisplayChoice(id: b.id, name: b.name, frame: b.frame.offsetBy(dx: -3840, dy: 0))
        model.refresh([moved, a])
        XCTAssertEqual(model.selected, moved)
        XCTAssertEqual(model.profile, DisplayPreferences(orientation: .right, autohide: true, tileSize: 72))
        model.refresh([a])
        second.tileSize.wrappedValue = 128
        second.runningItems.wrappedValue = .mirror
        XCTAssertEqual(model.selected, a)
        XCTAssertEqual(model.profile, DisplayPreferences(isEnabled: false, orientation: .left, tileSize: 32, runningItems: .local))
        model.refresh([])
        XCTAssertNil(model.selected)
        model.refresh([a, b])
        model.edit(a).wrappedValue = DisplayPreferences()
        model.select(b)
        XCTAssertEqual(model.profile.tileSize, 72)
        model.editAppearance.theme.wrappedValue = .dark
        model.editAppearance.showsWindowCounts.wrappedValue = true
        let reopened = DisplaySettingsModel(defaults: try XCTUnwrap(UserDefaults(suiteName: name)), displays: [b, a])
        XCTAssertEqual(reopened.profile, model.profile)
        XCTAssertEqual(reopened.appearance, DockAppearance(theme: .dark, showsWindowCounts: true))
        reopened.select(a)
        XCTAssertEqual(reopened.profile, DisplayPreferences())
        reopened.editAppearance.wrappedValue = DockAppearance()
        XCTAssertNil(defaults.object(forKey: DisplayPreferenceConstants.appearanceKey))
    }

    @MainActor func testNarrowLayoutWrapsTheNameAndEmptyTopologyStillExposesAppearance() throws {
        _ = NSApplication.shared
        let name = "DockEcho.DisplayPageWidth." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let controller = DockController(realDock: RealDockWatcher(), defaults: defaults, present: { _ in })
        let width: CGFloat = 431 // 680 pt window less sidebar, divider and two page margins.
        func height(_ displays: [DisplayChoice]) -> CGFloat {
            let page = DisplaySettingsPage(controller: controller, displays: { displays })
            let size = NSHostingView(rootView: page.frame(width: width)).fittingSize
            XCTAssertEqual(size.width, width)
            return size.height
        }
        let long = DisplayChoice(id: a.id, name: String(repeating: "会议室外接显示器", count: 9), frame: a.frame)
        XCTAssertGreaterThan(height([long]), height([a]))
        XCTAssertLessThan(height([]), height([a]))
        XCTAssertGreaterThan(height([]), 0)
    }

    @MainActor func testNativeControlsAndDefaultActionsSurviveClosingAndReopeningThePage() throws {
        _ = NSApplication.shared
        let name = "DockEcho.DisplayPage." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let screens = [a, b]
        DisplayPreferences(tileSize: 56).save(for: a.id, defaults: defaults)
        DockAppearance(cornerRadius: 12).save(defaults: defaults)

        func open() throws -> NSPanel {
            let controller = DockController(realDock: RealDockWatcher(),
                                            defaults: try XCTUnwrap(UserDefaults(suiteName: name)), present: { _ in })
            let page = DisplaySettingsPage(controller: controller, displays: { screens })
            let host = NSHostingView(rootView: page.frame(width: 431))
            let window = NSPanel(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                 styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            XCTAssertFalse(window.isVisible)
            return window
        }
        func controls<T: NSControl>(_ type: T.Type, in panel: NSPanel) throws -> [T] {
            func collect(_ view: NSView) -> [T] {
                [view as? T].compactMap { $0 } + view.subviews.flatMap(collect)
            }
            let root = try XCTUnwrap(panel.contentView)
            return collect(root).sorted { $0.convert($0.bounds, to: root).midY < $1.convert($1.bounds, to: root).midY }
        }

        let first = try open()
        let segments = try controls(NSSegmentedControl.self, in: first)
        let switches = try controls(NSSwitch.self, in: first)
        let sliders = try controls(NSSlider.self, in: first)
        XCTAssertEqual(segments.map(\.selectedSegment), [0, 0, 0, 0])
        XCTAssertEqual(switches.map(\.state), [.off, .on, .off, .off, .off])
        XCTAssertEqual(sliders.map(\.isEnabled), [true, true, true])
        let temporary = try XCTUnwrap(switches.first)
        temporary.state = .on
        XCTAssertTrue(temporary.sendAction(temporary.action, to: temporary.target))
        let enabled = try XCTUnwrap(switches.dropFirst().first)
        enabled.state = .off
        XCTAssertTrue(enabled.sendAction(enabled.action, to: enabled.target))
        XCTAssertFalse(DisplayPreferences.load(for: a.id, defaults: defaults).isEnabled)
        XCTAssertTrue(DisplayPreferences.load(for: b.id, defaults: defaults).isEnabled)
        enabled.state = .on
        XCTAssertTrue(enabled.sendAction(enabled.action, to: enabled.target))
        for (control, selection) in zip(segments, [1, 1, 2, 2]) {
            control.selectedSegment = selection
            XCTAssertTrue(control.sendAction(control.action, to: control.target))
        }
        for (control, fraction) in zip(sliders, [0.5, 0.75, 0.5]) {
            control.doubleValue = control.minValue + fraction * (control.maxValue - control.minValue)
            XCTAssertTrue(control.sendAction(control.action, to: control.target))
        }
        XCTAssertEqual(DisplayPreferences.load(for: a.id, defaults: defaults).runningItems, .local)
        XCTAssertEqual(DisplayPreferences.load(for: b.id, defaults: defaults).runningItems, .mirror)
        // The third switch controls overlap. The separate fifth switch enables custom pins.
        let countSwitch = try XCTUnwrap(switches.dropFirst(3).first)
        countSwitch.state = .on
        XCTAssertTrue(countSwitch.sendAction(countSwitch.action, to: countSwitch.target))
        XCTAssertNil(defaults.object(forKey: PinSetDefaults.key))
        first.close()

        let again = try open()
        XCTAssertEqual(try controls(NSSegmentedControl.self, in: again).map(\.selectedSegment), [1, 1, 2, 2])
        XCTAssertEqual(try controls(NSSwitch.self, in: again).map(\.state), [.off, .on, .off, .on, .off])
        let model = DisplaySettingsModel(defaults: defaults, displays: screens)
        XCTAssertEqual(model.profile, DisplayPreferences(orientation: .left, autohide: false, tileSize: 72, runningItems: .local))
        XCTAssertEqual(model.appearance, DockAppearance(theme: .dark, opacity: 0.75, cornerRadius: 18, showsWindowCounts: true))
        // Use the same two bindings as the reset buttons, not a direct write to the preference domain.
        model.edit(a).wrappedValue = DisplayPreferences()
        model.editAppearance.wrappedValue = DockAppearance()
        again.close()

        let restored = try open()
        XCTAssertEqual(try controls(NSSegmentedControl.self, in: restored).map(\.selectedSegment), [0, 0, 0, 0])
        XCTAssertEqual(try controls(NSSwitch.self, in: restored).map(\.state), [.off, .on, .off, .off, .off])
        XCTAssertEqual(try controls(NSSlider.self, in: restored).map(\.isEnabled), [false, true, false])
        XCTAssertNil(defaults.object(forKey: DisplayPreferenceConstants.keyPrefix + a.id))
        XCTAssertNil(defaults.object(forKey: DisplayPreferenceConstants.appearanceKey))
        restored.close()
    }
}
