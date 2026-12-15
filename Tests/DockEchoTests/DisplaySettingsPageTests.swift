import SwiftUI
import XCTest
@testable import DockEcho

final class DisplaySettingsPageTests: XCTestCase {
    @MainActor func testBorderDefaultsAndInvalidValuesNeverRewriteOldPreferences() throws {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        DockAppearance(theme: .dark, opacity: 0.5, cornerRadius: 14).save(defaults: defaults)
        DockShelfTint(mode: .custom).save(defaults: defaults)
        let old = try XCTUnwrap(defaults.persistentDomain(forName: name)) as NSDictionary
        let model = DisplaySettingsModel(defaults: defaults, displays: [])
        XCTAssertEqual(model.shelfBorder, .original)
        XCTAssertEqual(defaults.persistentDomain(forName: name) as NSDictionary?, old)
        for value in ["future", "", 1, true, ["thin"], Data([1])] as [Any] {
            defaults.set(value, forKey: DockShelfBorder.key)
            let before = defaults.persistentDomain(forName: name) as NSDictionary?
            XCTAssertEqual(DisplaySettingsModel(defaults: defaults, displays: []).shelfBorder, .original)
            XCTAssertEqual(defaults.persistentDomain(forName: name) as NSDictionary?, before)
        }
        model.shelfBorder = .none
        XCTAssertEqual(DockShelfBorder.load(defaults: defaults), .none)
        model.shelfBorder = .original
        XCTAssertEqual(defaults.persistentDomain(forName: name) as NSDictionary?, old)
        model.resetAppearance()
        model.shelfBorder = .prominent
        XCTAssertFalse(model.usesDefaultAppearance)
        model.resetAppearance()
        XCTAssertTrue(model.usesDefaultAppearance)
        XCTAssertNil(defaults.object(forKey: DockShelfBorder.key))
    }

    @MainActor func testTintIsLocalAndRemembersOpaqueSRGBWhileOffUntilReset() throws {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        DockAppearance(theme: .dark, opacity: 0.41, cornerRadius: 12, showsWindowCounts: true).save(defaults: defaults)
        let old = try XCTUnwrap(defaults.data(forKey: DisplayPreferenceConstants.appearanceKey))
        let page = DisplaySettingsModel(defaults: defaults, displays: [])
        XCTAssertEqual(page.shelfTint.mode, .none)
        XCTAssertEqual(page.shelfTint.strength, 12)
        XCTAssertNil(defaults.object(forKey: ShelfTintDefaults.key))
        let color = try XCTUnwrap(DockShelfTint.SRGB.from(NSColor(displayP3Red: 1, green: 0, blue: 0, alpha: 0.5)))
        XCTAssertEqual(color, .init(red: 255, green: 0, blue: 0))
        XCTAssertEqual(color.color.colorSpace, .sRGB)
        XCTAssertEqual(color.color.alphaComponent, 1)
        page.shelfTint = DockShelfTint(mode: .custom, strength: 25, custom: color)
        page.shelfTint.mode = .none
        let reopened = DisplaySettingsModel(defaults: try XCTUnwrap(UserDefaults(suiteName: name)), displays: [])
        XCTAssertEqual(reopened.shelfTint, DockShelfTint(mode: .none, strength: 25, custom: color))
        reopened.shelfTint.mode = .custom
        XCTAssertEqual(DockShelfTint.load(defaults: defaults), DockShelfTint(mode: .custom, strength: 25, custom: color))
        XCTAssertEqual(defaults.data(forKey: DisplayPreferenceConstants.appearanceKey), old)
        reopened.editAppearance.wrappedValue = DockAppearance()
        reopened.shelfTint.mode = .none
        XCTAssertFalse(reopened.usesDefaultAppearance)
        reopened.resetAppearance()
        XCTAssertTrue(reopened.usesDefaultAppearance)
        XCTAssertEqual(reopened.shelfTint, DockShelfTint())
        XCTAssertNil(defaults.object(forKey: ShelfTintDefaults.key))
    }

    @MainActor func testBadTintDoesNotRewriteUserDataOnRead() throws {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        func data(_ mode: String, _ strength: Any, _ red: Any) throws -> Data {
            let value: [String: Any] = ["mode": mode, "strength": strength, "custom": ["red": red, "green": 0, "blue": 255]]
            return try PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
        }
        for value in try [Data([1]), data("future", 12, 0), data("accent", -1, 0), data("accent", 26, 0),
                          data("custom", Double.nan, 0), data("custom", 12, 256), data("custom", 12, -1),
                          data("custom", 12, "0"), data("custom", 12, true), data("custom", 12, 0.5)] {
            defaults.set(value, forKey: ShelfTintDefaults.key)
            XCTAssertEqual(DisplaySettingsModel(defaults: defaults, displays: []).shelfTint, DockShelfTint())
            XCTAssertEqual(defaults.data(forKey: ShelfTintDefaults.key), value)
        }
    }

    private let a = DisplayChoice(id: UUID().uuidString, name: "Studio Display",
                                  frame: NSRect(x: 0, y: 0, width: 1920, height: 1080))
    private let b = DisplayChoice(id: UUID().uuidString, name: "Studio Display",
                                  frame: NSRect(x: 1920, y: 0, width: 1920, height: 1080))

    @MainActor func testMaterialIsLocalAndPreservesOldAppearanceAndDisplayValues() throws {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let old: [String: Any] = ["theme": "dark", "opacity": 0.0, "cornerRadius": 12, "showsWindowCounts": true]
        let data = try PropertyListSerialization.data(fromPropertyList: old, format: .binary, options: 0)
        defaults.set(data, forKey: DisplayPreferenceConstants.appearanceKey)
        DisplayPreferences(isEnabled: false, orientation: .right, tileSize: 40).save(for: a.id, defaults: defaults)
        let screen = defaults.data(forKey: DisplayPreferenceConstants.keyPrefix + a.id)
        XCTAssertEqual(DockShelfMaterial.load(defaults: defaults), .translucent)
        defaults.set("future", forKey: DockShelfMaterial.key)
        let model = DisplaySettingsModel(defaults: defaults, displays: [a])
        XCTAssertEqual(model.shelfMaterial, .translucent)
        XCTAssertEqual(defaults.string(forKey: DockShelfMaterial.key), "future")
        model.shelfMaterial = .solid
        let reopened = DisplaySettingsModel(defaults: try XCTUnwrap(UserDefaults(suiteName: name)), displays: [a])
        XCTAssertEqual(reopened.shelfMaterial, .solid)
        XCTAssertEqual(reopened.appearance, DockAppearance(theme: .dark, opacity: 0, cornerRadius: 12, showsWindowCounts: true))
        XCTAssertEqual(defaults.data(forKey: DisplayPreferenceConstants.appearanceKey), data)
        reopened.resetAppearance()
        XCTAssertTrue(reopened.usesDefaultAppearance)
        reopened.shelfMaterial = .solid
        XCTAssertFalse(reopened.usesDefaultAppearance)
        reopened.resetAppearance()
        XCTAssertNil(defaults.object(forKey: DockShelfMaterial.key))
        XCTAssertNil(defaults.object(forKey: DisplayPreferenceConstants.appearanceKey))
        XCTAssertEqual(defaults.data(forKey: DisplayPreferenceConstants.keyPrefix + a.id), screen)
    }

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
        XCTAssertNil(model.selected)
        model.refresh([])
        XCTAssertNil(model.selected)
        model.refresh([a, b])
        XCTAssertEqual(model.selected, b)
        second.tileSize.wrappedValue = 128
        XCTAssertEqual(model.profile.tileSize, 72)
        model.select(a)
        XCTAssertEqual(model.profile, DisplayPreferences(isEnabled: false, orientation: .left, tileSize: 32, runningItems: .local))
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

    @MainActor func testReconnectionNeverGuessesByNamePositionOrTemporaryNumber() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = DisplaySettingsModel(defaults: defaults, displays: [])
        model.refresh([a, b])
        XCTAssertEqual(model.selected, a)
        model.select(b)
        let third = DisplayChoice(id: UUID().uuidString, name: b.name, frame: b.frame)
        model.refresh([a, third])
        XCTAssertNil(model.selected)
        model.select(b)
        XCTAssertNil(model.selected)
        model.edit(a).isEnabled.wrappedValue = false
        model.refresh([b, a])
        XCTAssertEqual(model.selected, b)
        let duplicate = DisplayChoice(id: b.id, name: a.name, frame: a.frame)
        model.refresh([b, duplicate, a])
        XCTAssertNil(model.selected)
        XCTAssertEqual(model.displays, [a])
        model.refresh([duplicate, a])
        XCTAssertNil(model.selected)
        model.refresh([a])
        model.select(a)
        model.refresh([b, a])
        XCTAssertEqual(model.selected, a)

        let temporary = DisplayChoice(id: "42", name: b.name, frame: b.frame)
        model.refresh([a, temporary])
        model.select(temporary)
        XCTAssertEqual(model.selected, temporary)
        let stale = model.edit(temporary)
        model.refresh([])
        model.refresh([temporary])
        XCTAssertNil(model.selected)
        model.select(temporary)
        stale.notificationBadge.wrappedValue = .hidden
        XCTAssertEqual(model.profile.notificationBadge, .number)
        XCTAssertTrue(defaults.persistentDomain(forName: suite)?.isEmpty ?? true)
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
            let host = NSHostingView(rootView: page.frame(width: 431).environment(\.settingsSearchPage, .displays))
            let window = NSPanel(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                 styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .aqua)
            window.contentView = host
            LaunchGroupUI(window: window).settle()
            return window
        }
        func controls<T: NSControl>(_ type: T.Type, in panel: NSPanel) -> [T] {
            LaunchGroupUI(window: panel).controls(type).sorted {
                $0.convert($0.bounds, to: nil).midY > $1.convert($1.bounds, to: nil).midY
            }
        }
        func target<T: NSControl>(_ key: String, in panel: NSPanel) throws -> T {
            let root = try XCTUnwrap(panel.contentView)
            let item = try XCTUnwrap(SettingsSearchIndex.item(key))
            return try XCTUnwrap(SettingsSearchLocation(item, in: root)?.control as? T, key)
        }

        let first = try open()
        let ui = LaunchGroupUI(window: first)
        let sample = try XCTUnwrap(ui.controls(DockShelfView.self).first)
        let size = sample.bounds.size
        XCTAssertEqual(sample.layer?.cornerRadius, 12)
        let defaultSegments = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 1, 0, 1, 0]
        XCTAssertEqual(controls(NSSegmentedControl.self, in: first).map(\.selectedSegment), defaultSegments)
        let mark: NSSegmentedControl = try target("running-mark", in: first)
        XCTAssertEqual((0..<mark.segmentCount).map { mark.label(forSegment: $0) }, ["原样", "隐藏时空心"])
        let names: NSSegmentedControl = try target("hover-name", in: first)
        XCTAssertEqual((0..<names.segmentCount).map { names.label(forSegment: $0) }, ["原样", "停留后", "关闭"])
        // 暂时隐藏、窗口数量、本屏启用、接缝保护、重叠隐藏、原生全屏、固定工具集。
        let defaultSwitches: [NSControl.StateValue] = [.off, .off, .on, .on, .off, .off, .off]
        XCTAssertEqual(controls(NSSwitch.self, in: first).map(\.state), defaultSwitches)
        XCTAssertEqual(controls(NSSlider.self, in: first).map(\.isEnabled), [false, true, true, true, true, false])
        XCTAssertEqual(SettingsSearchIndex.results(for: "对齐").first?.key, DockAlignment.searchKey)
        XCTAssertEqual(SettingsSearchIndex.results(for: "离边距离").first?.key, DockEdgeDistance.searchKey)
        let alignment: NSSegmentedControl = try target(DockAlignment.searchKey, in: first)
        XCTAssertEqual((0..<3).map { alignment.label(forSegment: $0) }, ["左", "中", "右"])
        let temporary: NSSwitch = try target("hide", in: first)
        temporary.state = .on
        XCTAssertTrue(temporary.sendAction(temporary.action, to: temporary.target))
        let enabled: NSSwitch = try target("enabled", in: first)
        enabled.state = .off
        XCTAssertTrue(enabled.sendAction(enabled.action, to: enabled.target))
        XCTAssertFalse(DisplayPreferences.load(for: a.id, defaults: defaults).isEnabled)
        XCTAssertTrue(DisplayPreferences.load(for: b.id, defaults: defaults).isEnabled)
        enabled.state = .on
        XCTAssertTrue(enabled.sendAction(enabled.action, to: enabled.target))
        for (key, selection) in [("appearance-preview", 1), ("theme", 2), ("shelf-border", 2),
                                 (DockShelfShadow.searchKey, 1), ("running-mark", 1), ("hover-name", 2), ("running", 1),
                                 (RecentAppMode.searchKey, 1), ("position", 1),
                                 ("autohide", 2), ("icon-spacing", 0)] {
            let control: NSSegmentedControl = try target(key, in: first)
            control.selectedSegment = selection
            XCTAssertTrue(control.sendAction(control.action, to: control.target))
        }
        ui.settle()
        let side: NSSegmentedControl = try target(DockAlignment.searchKey, in: first)
        XCTAssertEqual((0..<3).map { side.label(forSegment: $0) }, ["上", "中", "下"])
        side.selectedSegment = 2
        XCTAssertTrue(side.sendAction(side.action, to: side.target))
        XCTAssertEqual(sample.appearance?.name, .darkAqua)
        for (key, fraction) in [("opacity", 0.0), ("opacity", 0.75), ("radius", 0.5), ("icon-size", 0.5),
                                (DockEdgeDistance.searchKey, 0), (DockEdgeDistance.searchKey, 1)] {
            let control: NSSlider = try target(key, in: first)
            XCTAssertTrue(first.makeFirstResponder(control))
            control.doubleValue = control.minValue + fraction * (control.maxValue - control.minValue)
            XCTAssertTrue(control.sendAction(control.action, to: control.target))
            ui.settle()
            XCTAssertTrue(first.firstResponder === control)
            XCTAssertTrue(ui.controls(DockShelfView.self).first === sample)
            XCTAssertEqual(sample.bounds.size, size)
            if key == "opacity" { XCTAssertEqual(sample.alphaValue, fraction, accuracy: 0.001) }
        }
        XCTAssertEqual(sample.layer?.cornerRadius, 18)
        XCTAssertEqual(DisplayPreferences.load(for: a.id, defaults: defaults).runningItems, .local)
        XCTAssertEqual(DisplayPreferences.load(for: b.id, defaults: defaults).runningItems, .mirror)
        XCTAssertEqual(DisplayPreferences.load(for: a.id, defaults: defaults).recentApps, .hidden)
        XCTAssertEqual(DisplayPreferences.load(for: b.id, defaults: defaults).recentApps, .system)
        let countSwitch: NSSwitch = try target("counts", in: first)
        countSwitch.state = .on
        XCTAssertTrue(countSwitch.sendAction(countSwitch.action, to: countSwitch.target))
        XCTAssertNil(defaults.object(forKey: PinSetDefaults.key))
        first.close()

        let again = try open()
        XCTAssertEqual(controls(NSSegmentedControl.self, in: again).map(\.selectedSegment),
                       [0, 0, 2, 0, 2, 0, 1, 1, 2, 1, 1, 1, 2, 2, 0, 1, 0, 0, 0])
        XCTAssertEqual(controls(NSSwitch.self, in: again).map(\.state), [.off, .on, .on, .on, .off, .off, .off])
        let model = DisplaySettingsModel(defaults: defaults, displays: screens)
        XCTAssertEqual(model.profile, DisplayPreferences(orientation: .left, alignment: .end, edgeDistance: 16,
                                                         autohide: false, tileSize: 72,
                                                         iconSpacing: .compact, runningItems: .local, recentApps: .hidden))
        XCTAssertEqual(model.appearance, DockAppearance(theme: .dark, opacity: 0.75, cornerRadius: 18, showsWindowCounts: true))
        let reopened = LaunchGroupUI(window: again)
        let restoredSample = try XCTUnwrap(reopened.controls(DockShelfView.self).first)
        XCTAssertEqual(restoredSample.appearance?.name, .darkAqua)
        XCTAssertEqual(restoredSample.alphaValue, 0.75)
        XCTAssertEqual(restoredSample.layer?.cornerRadius, 18)
        try reopened.click("恢复此屏默认设置")
        XCTAssertEqual(DisplayPreferences.load(for: a.id, defaults: defaults), DisplayPreferences())
        XCTAssertEqual(RunningAppMark.load(defaults: defaults), .hollowWhenHidden)
        XCTAssertEqual(DockShelfShadow.load(defaults: defaults), .soft)
        XCTAssertEqual(HoverNameMode.load(defaults: defaults), .off)
        XCTAssertEqual(DockShelfBorder.load(defaults: defaults), .thin)
        XCTAssertEqual(DockAppearance.load(defaults: defaults), model.appearance)
        XCTAssertEqual(restoredSample.alphaValue, 0.75)
        try reopened.click("恢复默认外观")
        XCTAssertNil(restoredSample.appearance)
        XCTAssertEqual(restoredSample.alphaValue, 1)
        XCTAssertEqual(restoredSample.layer?.cornerRadius, DockPreviewSample.metrics.cornerRadius)
        again.close()

        let restored = try open()
        XCTAssertEqual(controls(NSSegmentedControl.self, in: restored).map(\.selectedSegment), defaultSegments)
        XCTAssertNil(defaults.object(forKey: RunningAppMark.key))
        XCTAssertNil(defaults.object(forKey: DockShelfShadow.key))
        XCTAssertNil(defaults.object(forKey: HoverNameMode.key))
        XCTAssertEqual(controls(NSSwitch.self, in: restored).map(\.state), defaultSwitches)
        XCTAssertEqual(controls(NSSlider.self, in: restored).map(\.isEnabled), [false, true, false, true, false, false])
        XCTAssertNil(defaults.object(forKey: DisplayPreferenceConstants.keyPrefix + a.id))
        XCTAssertNil(defaults.object(forKey: DisplayPreferenceConstants.appearanceKey))
        XCTAssertNil(defaults.object(forKey: DockShelfBorder.key))
        restored.close()
    }
}
