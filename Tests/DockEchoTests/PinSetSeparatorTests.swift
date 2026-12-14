import AppKit
import Carbon.HIToolbox
import XCTest
@testable import DockEcho

@MainActor
final class PinSetSeparatorTests: XCTestCase {
    private let apps = ToolApplications()
    private let suite = UUID().uuidString
    private lazy var defaults = UserDefaults(suiteName: suite)!

    override func tearDown() {
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        apps.clean()
    }

    private func makeStore(_ count: Int = 3) throws -> PinSetStore {
        _ = NSApplication.shared
        let store = PinSetStore(defaults: defaults)
        store.setEnabled(true)
        store.create()
        let id = try XCTUnwrap(store.active?.id)
        for i in 1...count {
            store.add(try apps.make("应用 \(i)", identifier: "test.\(i)"), to: id)
        }
        XCTAssertNil(store.issue)
        return store
    }

    private func items(_ set: PinSet) -> [DockItem] {
        DockModel.items(settings: DockSettings(), urls: [], runningIDs: [], defaults: defaults, fixed: set) { _ in [] }
    }

    func testLegacyAndBadDecorationDoNotReplacePinsOrRewriteBytes() throws {
        let store = try makeStore()
        let group = try XCTUnwrap(store.active)
        store.create()
        let raw = try XCTUnwrap(defaults.data(forKey: PinSetDefaults.key))
        var root = try XCTUnwrap(JSONSerialization.jsonObject(with: raw) as? [String: Any])
        var groups = try XCTUnwrap(root["groups"] as? [[String: Any]])
        groups[1]["separatorBefore"] = ["test.2"]
        for field: Any? in [nil, false, ["id": 4], ["test.2", 1], ["absent"], ["test.2", "test.2", "absent"]] {
            groups[0]["separatorBefore"] = field
            root["groups"] = groups
            let bytes = try JSONSerialization.data(withJSONObject: root)
            defaults.set(bytes, forKey: PinSetDefaults.key)
            let restored = PinSetStore(defaults: defaults)
            XCTAssertNil(restored.issue)
            XCTAssertEqual(restored.groups.map(\.applications), store.groups.map(\.applications))
            XCTAssertEqual(restored.selected, store.selected)
            let first = try XCTUnwrap(restored.groups.first)
            XCTAssertEqual(first.id, group.id)
            let expected = (field as? [String])?.contains("test.2") == true
            XCTAssertEqual(items(first).filter(\.startsPinSection).map(\.id), expected ? ["test.2"] : [])
            XCTAssertEqual(defaults.data(forKey: PinSetDefaults.key), bytes)
        }
    }

    func testMissingNeighborsMoveSwapAndRemovalFollowGroupIdentity() throws {
        let store = try makeStore(4)
        let group = try XCTUnwrap(store.active)
        let appsInOrder = group.applications
        let second = appsInOrder[1], third = appsInOrder[2]
        func lines() throws -> [String] {
            let restored = try XCTUnwrap(PinSetStore(defaults: defaults).active)
            XCTAssertEqual(restored, store.active)
            return items(restored).filter(\.startsPinSection).map(\.id)
        }
        store.toggleSeparator(before: second, in: group)
        store.toggleSeparator(before: third, in: group) // retained pre-edit callback
        XCTAssertEqual(try lines(), ["test.2"])
        store.move(second, in: group.id, up: true)
        XCTAssertEqual(try lines(), [])
        store.move(second, in: group.id, up: false)
        XCTAssertEqual(try lines(), ["test.2"])
        defaults.set(true, forKey: CopyPinSwapDefaults.enabled)
        let source = try XCTUnwrap(items(try XCTUnwrap(store.active)).first { $0.pin == second })
        let display = ScreenGeometry.displayKey(try XCTUnwrap(NSScreen.screens.first))
        let request = try XCTUnwrap(store.copyPinSwap(for: source, on: display))
        XCTAssertTrue(store.swap(request, with: 3))
        XCTAssertEqual(try lines(), ["test.2"])
        XCTAssertFalse(store.swap(request, with: 0))
        store.toggleSeparator(before: third, in: try XCTUnwrap(store.active))
        XCTAssertEqual(try lines(), ["test.3", "test.2"])
        // 交换后的实际顺序是 1、4、3、2。逐个移走左侧邻项，首个有效应用永远不画线。
        for (i, expected) in [(0, ["test.3", "test.2"]), (3, ["test.2"]), (2, [])] {
            try FileManager.default.moveItem(at: appsInOrder[i].url, to: apps.root.appendingPathComponent("old-\(i)"))
            XCTAssertEqual(try lines(), expected)
        }
        store.remove(second, from: group.id)
        store.add(second.url, to: group.id)
        XCTAssertEqual(store.active?.separatorBefore, ["test.3"])
        store.remove(third, from: group.id)
        store.add(try apps.make("替换安装", identifier: "test.3"), to: group.id)
        XCTAssertEqual(store.active?.separatorBefore, [])
        XCTAssertEqual(try lines(), [])
    }

    func testSharedCopiesRefreshOnlyAffectedLayersAndKeepDigitsAndRecents() throws {
        let store = try makeStore()
        let group = try XCTUnwrap(store.active)
        let second = group.applications[1]
        let recent = try apps.make("最近", identifier: "test.recent")
        store.create()
        let other = try XCTUnwrap(store.active?.id)
        group.applications.forEach { store.add($0.url, to: other) }
        store.select(group.id)
        let fixture = try OverlapFixture(suite: suite, reopening: false)
        defer { fixture.close() }
        let c = SampleScreen(0xBA13, fixture.left.frame.offsetBy(dx: -2400, dy: 0))
        fixture.screens.append(c)
        let host = fixture.host, sets = host.panels.pinSets
        var builds = 0
        host.buildItems = { settings, _, defaults, group in
            builds += 1
            return DockModel.items(settings: settings, urls: [second.url], runningIDs: ["test.2"],
                                   defaults: defaults, fixed: group) { key in
                key == "recent-apps" ? [["tile-data": ["file-data": ["_CFURLString": recent.absoluteString]]]] : []
            }
        }
        fixture.save(DisplayPreferences(pinSetID: group.id), fixture.left)
        fixture.save(DisplayPreferences(pinSetID: other), c)
        host.applyDockSnapshot(DockSettings())
        let windows = try [fixture.main, fixture.left, c].map { try XCTUnwrap(fixture.copies[ScreenGeometry.displayID($0)]) }
        let icons = try windows.map { try XCTUnwrap(($0.contentView as? DockRootView)?.icons) }
        let layers = icons.map { $0.layer?.sublayers }
        let original = icons[0].items
        let before = builds
        sets.toggleSeparator(before: second, in: group)
        XCTAssertEqual(builds, before)
        XCTAssertNotEqual(layers[0], icons[0].layer?.sublayers)
        XCTAssertNotEqual(layers[1], icons[1].layer?.sublayers)
        XCTAssertEqual(layers[2], icons[2].layer?.sublayers)
        XCTAssertEqual(icons[2].items, original)
        XCTAssertEqual(icons[0].items, icons[1].items)
        XCTAssertEqual(icons[0].items.map(\.id), original.map(\.id))
        XCTAssertEqual(icons[0].items.filter(\.startsPinSection).map(\.id), ["test.2"])
        XCTAssertTrue(icons[0].items[2].isRunning)
        let hidden = DockModel.contents(icons[0].items, on: "A", mode: .mirror, sample: nil, recentApps: .hidden)
        XCTAssertEqual(hidden.items.filter(\.startsPinSection).map(\.id), ["test.2"])
        XCTAssertEqual(hidden.items.filter { $0.kind == .separator }.map(\.id), ["divider-2"])
        let registrar = TestShortcutRegistrar(), center = NotificationCenter()
        let keys = DockEchoShortcuts(defaults: fixture.defaults, registrar: registrar, notifications: center) { windows[0].displayID }
        let config = DockEchoSettings.isolated(fixture.defaults, shortcuts: keys, privacy: fixture.privacy, controller: host)
        let delegate = AppDelegate(settings: config, notifications: center)
        _ = delegate.startCommands()
        defer { delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
        var opened = [LaunchTarget]()
        host.activateItem = { item, _ in if let pin = item.pin { opened.append(pin) } }
        let mods = UInt32(controlKey | optionKey)
        keys.setPinModifiers(mods)
        let digit = try XCTUnwrap(ShortcutKey(code: UInt16(kVK_ANSI_2), modifiers: mods))
        let press = try XCTUnwrap(registrar.callbacks[digit])
        press()
        try FileManager.default.moveItem(at: group.applications[0].url, to: apps.root.appendingPathComponent("missing"))
        host.applyDockSnapshot(DockSettings())
        XCTAssertFalse(icons[0].items.contains(where: \.startsPinSection))
        press()
        fixture.privacy.presentationProtected = true
        press()
        XCTAssertEqual(opened, [second, second])
    }

    func testShortStripDoesNotRetargetAnExistingDragAfterAddingSpace() throws {
        let store = try makeStore()
        var group = try XCTUnwrap(store.active)
        let copy = DockWindow(defaults: defaults)
        let drag = FileDrag()
        defer { copy.close(); drag.draggingPasteboard.releaseGlobally() }
        let icons = try XCTUnwrap((copy.contentView as? DockRootView)?.icons)
        let screen = try XCTUnwrap(NSScreen.screens.first)
        drag.draggingDestinationWindow = copy
        XCTAssertTrue(drag.draggingPasteboard.writeObjects([apps.root as NSURL]))
        func position(at index: Int) throws {
            copy.update(items: items(group), settings: DockSettings(), on: screen)
            let tile = try XCTUnwrap(icons.visibleAppFrame(at: index))
            drag.draggingLocation = copy.convertPoint(fromScreen: NSPoint(x: tile.midX, y: tile.midY))
        }
        try position(at: 1)
        XCTAssertEqual(icons.draggingEntered(drag), .copy)
        group.separatorBefore = ["test.2"]
        try position(at: 2)
        XCTAssertEqual(icons.draggingUpdated(drag), [])
        XCTAssertFalse(icons.performDragOperation(drag))
        icons.draggingEnded(drag)
        drag.draggingSequenceNumber += 1
        XCTAssertEqual(icons.draggingEntered(drag), .copy)
        icons.draggingEnded(drag)
    }

    func testOnlyOffPageOrPageHeadChangeKeepsLiveLayersAndUpdatesNextPage() throws {
        let store = try makeStore(12)
        var group = try XCTUnwrap(store.active)
        group.separatorBefore = Set(group.applications.map(\.application.identifier))
        let copy = DockWindow(defaults: defaults)
        defer { copy.close() }
        let screen = SampleScreen(0xBA14, NSRect(x: 0, y: 0, width: 130, height: 130))
        copy.update(items: items(group).filter { $0.pin != nil }, settings: DockSettings(), on: screen)
        let icons = try XCTUnwrap((copy.contentView as? DockRootView)?.icons)
        icons.turnPage(to: 1)
        XCTAssertEqual(icons.pageRange, 2..<4)
        let layers = icons.layer?.sublayers
        group.separatorBefore.subtract(["test.3", "test.6"])
        XCTAssertTrue(copy.cacheHiddenSeparators(for: group))
        XCTAssertEqual(icons.layer?.sublayers, layers)
        XCTAssertEqual(icons.items, copy.items)
        XCTAssertFalse(copy.items[2].startsPinSection)
        icons.turnPage(to: 2)
        XCTAssertEqual(icons.pageRange, 4..<6)
        XCTAssertFalse(icons.layer?.sublayers?.contains { $0.frame.width == 1 } ?? true)
        group.separatorBefore.insert("test.6")
        XCTAssertFalse(copy.cacheHiddenSeparators(for: group))
    }

    func testPageEdgesLeaveNoLineOrHitTargetAndBrowseEveryInstallation() throws {
        let store = try makeStore(12)
        var group = try XCTUnwrap(store.active)
        group.separatorBefore = Set(group.applications.map(\.application.identifier))
        let list = items(group).filter { $0.pin != nil }
        let copy = DockWindow(defaults: defaults)
        let drag = FileDrag()
        defer { copy.close(); drag.draggingPasteboard.releaseGlobally() }
        let icons = try XCTUnwrap((copy.contentView as? DockRootView)?.icons)
        var hover: DockItem?
        icons.onHoverItem = { item, _, _ in hover = item }
        icons.mouseShortcuts.actions = MouseActions()
        icons.mouseShortcuts.actions.activate = { _, _ in XCTFail("separator activated") }
        drag.draggingDestinationWindow = copy
        XCTAssertTrue(drag.draggingPasteboard.writeObjects([apps.root as NSURL]))
        for edge in [DockOrientation.bottom, .left, .right] {
            // 16-point icons: two 18-point slots plus 10 points only between the two pins.
            let screen = SampleScreen(0xBA14, NSRect(x: 0, y: 0, width: 130, height: 130))
            copy.update(items: list, settings: DockSettings(orientation: edge), on: screen)
            copy.contentView?.layoutSubtreeIfNeeded()
            XCTAssertEqual(icons.pages.ranges, stride(from: 0, to: 12, by: 2).map { $0..<$0+2 })
            icons.turnPage(to: 0)
            var selection = try XCTUnwrap(CopySelection.first(in: icons))
            for i in list.indices {
                XCTAssertEqual(selection.activationItem.pin, group.applications[i])
                XCTAssertEqual(selection.frame, icons.visibleAppFrame(at: i))
                let lines = try XCTUnwrap(icons.layer?.sublayers?.filter { edge.length(of: $0.frame) == 1 })
                XCTAssertEqual(lines.count, 1)
                let frame = try XCTUnwrap(lines.first?.frame)
                XCTAssertEqual(edge == .bottom ? frame.midX : frame.midY, 23, accuracy: 0.001)
                let point = icons.convert(NSPoint(x: frame.midX, y: frame.midY), to: nil)
                func event(_ type: NSEvent.EventType, at location: NSPoint) throws -> NSEvent {
                    try XCTUnwrap(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: 0,
                        windowNumber: copy.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
                }
                let tile = copy.convertPoint(fromScreen: NSPoint(x: selection.frame.midX, y: selection.frame.midY))
                icons.mouseMoved(with: try event(.mouseMoved, at: tile))
                XCTAssertEqual(hover?.pin, list[i].pin)
                icons.mouseMoved(with: try event(.mouseMoved, at: point))
                XCTAssertNil(hover)
                XCTAssertNil(icons.menu(for: try event(.rightMouseDown, at: point)))
                icons.mouseDown(with: try event(.leftMouseDown, at: point))
                icons.mouseUp(with: try event(.leftMouseUp, at: point))
                drag.draggingLocation = point
                XCTAssertEqual(icons.draggingEntered(drag), [])
                XCTAssertFalse(icons.performDragOperation(drag))
                icons.draggingEnded(drag)
                selection = try XCTUnwrap(selection.moved(in: icons, forward: true))
            }
            XCTAssertEqual(selection.item, list.first)
        }
    }
}
