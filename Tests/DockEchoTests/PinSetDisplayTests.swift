import AppKit
import SwiftUI
import XCTest
@testable import DockEcho

/// One controller, two real (unordered) DockWindows. OverlapFixture supplies the extra screens
/// and the native Dock location. Only the app list, system tiles and window samples are fixtures.
@MainActor
final class PinSetDisplayTests: XCTestCase {
    private let apps = ToolApplications()
    override func tearDown() { apps.clean() }

    private func fixture(running: [URL] = []) throws -> OverlapFixture {
        let f = try OverlapFixture()
        let calendar = URL(fileURLWithPath: "/System/Applications/Calendar.app", isDirectory: true)
        f.host.buildItems = { _, _, defaults, group in
            DockModel.items(settings: DockSettings(), urls: running, runningIDs: Set(running.map(DockModel.appID)),
                            defaults: defaults, fixed: group) { key in
                key == "persistent-apps" ? [["tile-data": ["file-data": ["_CFURLString": calendar.absoluteString]]]] : []
            }
        }
        f.host.reconcileWindows()
        f.host.panels.pinSets.setEnabled(true)
        return f
    }

    private func group(_ store: PinSetStore, _ app: URL) throws -> UUID {
        store.create()
        let id = try XCTUnwrap(store.active?.id)
        store.add(app, to: id)
        XCTAssertNil(store.issue)
        return id
    }

    private func copy(_ f: OverlapFixture, _ screen: NSScreen) throws -> DockWindow {
        try XCTUnwrap(f.copies[ScreenGeometry.displayID(screen)])
    }

    private func check(_ window: DockWindow, _ pins: [URL], file: StaticString = #filePath, line: UInt = #line) {
        let icons = (window.contentView as? DockRootView)?.icons
        XCTAssertEqual(window.items, icons?.items, file: file, line: line)
        XCTAssertEqual(window.items.compactMap { $0.pin?.url }, pins, file: file, line: line)
        XCTAssertEqual(window.items.last?.kind, .trash, file: file, line: line)
    }

    func testOverridesSurviveGlobalSwitchEditsRefreshReorderAndReconnect() throws {
        let f = try fixture()
        defer { f.close() }
        let sets = f.host.panels.pinSets
        let main = try copy(f, f.main), left = try copy(f, f.left)
        let system = main.items
        let a = try apps.make("A", identifier: "test.a"), b = try apps.make("B", identifier: "test.b")
        let dev = try group(sets, a), read = try group(sets, b)
        f.save(DisplayPreferences(pinSetID: dev), f.main)
        check(main, [a])
        check(left, [b])
        let icons = try XCTUnwrap((main.contentView as? DockRootView)?.icons)
        let layer = try XCTUnwrap(icons.layer?.sublayers?.first { $0.contents != nil })
        sets.select(nil)
        XCTAssertEqual(left.items, system)
        check(main, [a])
        XCTAssertTrue(icons.layer?.sublayers?.contains(layer) == true, "Unchanged overrides keep their gestures and layers")
        f.save(DisplayPreferences(pinSetID: read), f.left)
        sets.select(dev)
        sets.add(b, to: dev)
        check(main, [a, b])
        check(left, [b])
        f.defaults.set(true, forKey: FileTrayConstants.enabledKey)
        f.host.refreshAccessoryItems()
        for window in [main, left] { XCTAssertEqual(window.items.suffix(2).map(\.kind), [.fileTray, .trash]) }
        f.defaults.set(false, forKey: FileTrayConstants.enabledKey)
        f.host.refreshAccessoryItems()
        f.host.rebuildWindows()
        let rebuilt = try copy(f, f.left)
        XCTAssertFalse(left === rebuilt)
        check(rebuilt, [b])
        f.screens = [f.main, f.right]
        f.host.reconcileWindows()
        XCTAssertEqual(f.host.diagnostics().filter { $0.hasPrefix("Copy ") }.count, 1)
        f.screens = [f.left, f.main, f.right]
        f.host.reconcileWindows()
        let reconnected = try copy(f, f.left)
        XCTAssertFalse(reconnected === rebuilt)
        check(reconnected, [b])
        check(try copy(f, f.main), [a, b])
        sets.delete(dev)
        XCTAssertEqual(try copy(f, f.main).items, system)
        check(reconnected, [b])
        sets.setEnabled(false) // The global choice is already system, but the left copy must change.
        XCTAssertEqual(reconnected.items, system)
        sets.setEnabled(true)
        check(reconnected, [b])
        sets.select(read)
        check(try copy(f, f.main), [b])
    }

    func testSlotUsesOnlyTheCurrentCopyAndItsExactInstallation() throws {
        let first = try apps.make("First", identifier: "test.first")
        let a = try apps.make("A/Same"), b = try apps.make("B/Same")
        let extra = try apps.make("Extra", identifier: "test.extra")
        let f = try fixture(running: [extra, b])
        defer { f.close() }
        let sets = f.host.panels.pinSets
        let dev = try group(sets, first)
        sets.add(a, to: dev)
        let read = try group(sets, first)
        sets.add(b, to: read)
        f.save(DisplayPreferences(pinSetID: dev), f.main)
        let copy = try copy(f, f.main)
        var opened = [URL]()
        var destination: NSScreen?
        f.host.activateItem = { item, screen in
            opened.append(item.url)
            destination = screen
        }
        func press(_ screen: NSScreen, index: Int = 1) {
            f.host.activatePin(at: index, on: ScreenGeometry.displayID(screen))
        }
        press(f.main)
        XCTAssertNil(destination)
        f.defaults.set(true, forKey: GeneralPreference.openOnClickedDisplay.key)
        press(f.left)
        XCTAssertTrue(destination === f.left)
        XCTAssertEqual(opened, [a, b])
        opened.removeAll()

        // Remove the first installation, then refresh without the extra running app.
        try FileManager.default.moveItem(at: first, to: apps.root.appendingPathComponent("Old"))
        XCTAssertEqual(copy.items.filter(\.runningOnly).map(\.url), [extra])
        f.host.buildItems = { settings, _, defaults, group in
            DockModel.items(settings: settings, urls: [], runningIDs: [], defaults: defaults, fixed: group) { _ in [] }
        }
        f.host.reconcileWindows()
        check(copy, [a])
        XCTAssertTrue(copy.items.filter(\.runningOnly).isEmpty)
        press(f.main, index: 0)
        press(f.main, index: 2)
        press(f.main)
        XCTAssertEqual(opened, [a])
        XCTAssertTrue(destination === f.main)
        opened.removeAll()

        // Old tile still present until the next installation tick. Do not open its replacement or B.
        try FileManager.default.moveItem(at: a, to: apps.root.appendingPathComponent("Original"))
        _ = try apps.make("A/Same")
        check(copy, [a])
        press(f.main)
        press(f.right) // Native Dock only, even though global has a valid second app.
        f.privacy.presentationProtected = true
        press(f.left)
        f.privacy.presentationProtected = false
        f.screens = [f.main, f.right]
        press(f.left) // Disconnected before reconciliation.
        f.screens.insert(f.left, at: 1)
        f.host.copiesHidden = true
        press(f.left)
        f.host.copiesHidden = false
        f.save(DisplayPreferences(isEnabled: false), f.left)
        press(f.left)
        XCTAssertTrue(opened.isEmpty)
    }

    func testSlotsNeverUseSystemPinsRunningAppsOrAnEmptyOverride() throws {
        let app = try apps.make("A", identifier: "test.a")
        let f = try fixture(running: [app])
        defer { f.close() }
        let sets = f.host.panels.pinSets
        let custom = try group(sets, app)
        sets.create()
        f.save(DisplayPreferences(pinSetID: sets.active?.id), f.main)
        sets.select(custom)
        var opened = [URL]()
        f.host.activateItem = { item, _ in opened.append(item.url) }
        let main = ScreenGeometry.displayID(f.main)
        f.host.activatePin(at: 0, on: main)
        sets.select(nil)
        f.save(DisplayPreferences(), f.main)
        f.host.activatePin(at: 0, on: main)
        f.host.activatePin(at: 1, on: main)
        sets.select(custom)
        f.host.activatePin(at: 0, on: main)
        sets.setEnabled(false)
        f.host.activatePin(at: 0, on: main)
        XCTAssertEqual(opened, [app])
    }

    func testNativePickerKeepsExplicitChoiceEvenWhenItMatchesGlobal() throws {
        let f = try fixture()
        defer { f.close() }
        let sets = f.host.panels.pinSets
        let a = try apps.make("A", identifier: "test.a"), b = try apps.make("B", identifier: "test.b")
        let dev = try group(sets, a), read = try group(sets, b)
        sets.rename(dev, to: "开发")
        sets.rename(read, to: "评审")
        let main = try copy(f, f.main), left = try copy(f, f.left)
        let displays = [f.main, f.left].map {
            DisplayChoice(id: ScreenGeometry.displayKey($0), name: "Studio Display", frame: $0.frame)
        }
        let page = DisplaySettingsPage(controller: f.host, displays: { displays })
        let view = NSHostingView(rootView: page.frame(width: 431))
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = view
        defer { panel.close() }
        let ui = LaunchGroupUI(window: panel)
        ui.settle()
        func picker() throws -> NSPopUpButton {
            try XCTUnwrap(ui.controls(NSPopUpButton.self).first { $0.itemTitles.first == "跟随全局" })
        }
        func choose(_ name: String) throws {
            let menu = try XCTUnwrap(try picker().menu)
            let row = try XCTUnwrap(menu.item(withTitle: name))
            menu.performActionForItem(at: menu.index(of: row))
            ui.settle()
            XCTAssertEqual(try picker().titleOfSelectedItem, name)
        }
        XCTAssertEqual(try picker().titleOfSelectedItem, "跟随全局")
        try choose("评审")
        let menu = NSMenu()
        f.host.panels.pinSetMenu.add(to: menu)
        try PinSetCopy.choose("开发", from: menu)
        ui.settle()
        check(main, [b])
        check(left, [a])
        try ui.choose(displays[1].label(in: displays))
        XCTAssertEqual(try picker().titleOfSelectedItem, "跟随全局")
        try choose("开发")
        try ui.choose(displays[0].label(in: displays))
        XCTAssertEqual(try picker().titleOfSelectedItem, "评审")
        try choose("跟随全局")
        XCTAssertNil(DisplayPreferences.load(for: displays[0].id, defaults: f.defaults).pinSetID)
        check(main, [a])
        try choose("评审")
        try PinSetCopy.choose("评审", from: menu)
        ui.settle()
        try ui.click("删除组…")
        try ui.click("确认删除")
        XCTAssertEqual(try picker().titleOfSelectedItem, "跟随全局")
        check(main, [])
        check(left, [a])
        try PinSetCopy.choose("开发", from: menu)
        ui.settle()
        check(main, [a])
        XCTAssertEqual(try picker().titleOfSelectedItem, "跟随全局")
        try ui.choose(displays[1].label(in: displays))
        sets.setEnabled(false)
        ui.settle()
        XCTAssertFalse(ui.controls(NSPopUpButton.self).contains { $0.itemTitles.contains("跟随全局") })
        sets.setEnabled(true)
        ui.settle()
        XCTAssertEqual(try picker().titleOfSelectedItem, "开发")
        sets.rename(dev, to: "跟随全局")
        ui.settle()
        XCTAssertEqual(try picker().titleOfSelectedItem, "指定：跟随全局")
        sets.rename(dev, to: String(repeating: "长", count: PinSetDefaults.nameLimit))
        ui.settle()
        try ui.capture("display-pins")
        try choose("跟随全局")
        XCTAssertNil(f.defaults.object(forKey: DisplayPreferenceConstants.keyPrefix + displays[1].id))
    }

    func testLocalFilterRunsAfterResolvingPinsAndMirrorKeepsRemoteApps() async throws {
        let a = try apps.make("A", identifier: "test.a"), b = try apps.make("B", identifier: "test.b")
        let f = try fixture(running: [a, b])
        defer { f.close() }
        let sets = f.host.panels.pinSets
        let dev = try group(sets, a)
        _ = try group(sets, b)
        let main = try copy(f, f.main), left = try copy(f, f.left)
        let displays = [RunningSample.screen(1, ScreenGeometry.displayKey(f.main), x: 0),
                        RunningSample.screen(2, ScreenGeometry.displayKey(f.left), x: -1000)]
        f.host.readWindows = { _, _, _ in
            DockWindowCounts.counts(in: [RunningSample.row(-600)], owners: [1: "test.b"], displays: displays)
        }
        f.save(DisplayPreferences(runningItems: .local, pinSetID: dev), f.main)
        try await f.finish()
        check(main, [a])
        XCTAssertTrue(main.items.filter(\.runningOnly).isEmpty)
        check(left, [b])
        XCTAssertEqual(left.items.filter(\.runningOnly).map(\.url), [a])
        f.save(DisplayPreferences(runningItems: .mirror, pinSetID: dev), f.main)
        XCTAssertEqual(main.items.filter(\.runningOnly).map(\.url), [b])
        f.save(DisplayPreferences(), f.main)
        XCTAssertEqual(main.items, left.items)
    }

    func testTickChecksOverrideWhenGlobalIsSystemAndSeparatesSameIdentifier() async throws {
        let f = try fixture()
        defer { f.close() }
        let sets = f.host.panels.pinSets
        let a = try apps.make("A/同名"), b = try apps.make("B/同名")
        let dev = try group(sets, a)
        let read = try group(sets, b)
        let main = try copy(f, f.main), left = try copy(f, f.left)
        f.save(DisplayPreferences(pinSetID: dev), f.main)
        let saved = apps.root.appendingPathComponent("原件")
        try FileManager.default.moveItem(at: a, to: saved)
        _ = try apps.make("A/同名")
        // Reassign another screen before the tick. Its settings must not hide a change to A.
        f.save(DisplayPreferences(pinSetID: read), f.left)
        f.save(DisplayPreferences(), f.left)
        func tick() async {
            let changed = expectation(description: "Installation changed")
            let observer = sets.changed.sink { if $0 { changed.fulfill() } }
            sets.checkInstallations()
            await fulfillment(of: [changed], timeout: 3)
            observer.cancel()
        }
        await tick()
        check(main, [])
        check(left, [b])
        XCTAssertTrue(sets.missing.isEmpty, "The global editor belongs to B")
        sets.select(nil)
        try FileManager.default.moveItem(at: a, to: apps.root.appendingPathComponent("替换件"))
        try FileManager.default.moveItem(at: saved, to: a)
        await tick()
        check(main, [a])
        check(left, [])
    }
}
