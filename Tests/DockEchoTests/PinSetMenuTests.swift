import AppKit
import XCTest
@testable import DockEcho

/// Two controller hosts share the same store. Both use the real copy layout on a single screen,
/// with synthetic Dock tiles, running processes, cover readiness and no ordered windows.
@MainActor
final class PinSetCopy {
    let host: DockController
    let window: DockWindow
    let icons: IconsView
    let system: [DockItem]
    let preview: PreviewWork

    init(_ store: PinSetStore, systemPin: URL, running: [URL]) throws {
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let id = ScreenGeometry.displayID(screen)
        let native = SampleDock(id: id)
        let defaults = store.defaults
        defaults.set(true, forKey: GeneralPreference.includePrimaryScreen.key)
        let privacy = PreviewPrivacy(defaults: defaults)
        preview = PreviewWork(privacy: privacy)
        var first: DockWindow?
        let controller = DockController(realDock: native, defaults: defaults, cover: native, privacy: privacy,
                                        pinSets: store) { if $0.displayID == id { first = $0 } }
        host = controller
        controller.buildItems = { settings, _, defaults, fixed in
            DockModel.items(settings: settings, urls: running, runningIDs: Set(running.map(DockModel.appID)),
                            defaults: defaults, fixed: fixed) { key in
                guard key == "persistent-apps" else { return [] }
                return [["tile-data": ["file-data": ["_CFURLString": systemPin.absoluteString]]],
                        ["tile-type": "spacer-tile"]]
            }
        }
        controller.readWindows = { _, _, _ in XCTFail("No window sampling expected"); return nil }
        let settings = DockSettings()
        system = controller.buildItems(settings, [], defaults, nil)
        controller.applyDockSnapshot(settings, items: controller.buildItems(settings, [], defaults, store.active))
        native.ready(true)
        window = try XCTUnwrap(first)
        icons = try XCTUnwrap((window.contentView as? DockRootView)?.icons)
        let mouse = MouseActions()
        mouse.activate = { _, _ in XCTFail("unexpected click") }
        icons.mouseShortcuts.actions = mouse
        controller.panels.launchGroups = LaunchGroupStore(defaults: defaults) { _, _, _, _ in XCTFail("launch group") }
        controller.onDismissPreviews = { [preview] in preview.hideNow() }
        controller.onHover = { [preview] event in
            guard case .app(let target) = event, target.pinnedItem != nil else { return }
            preview.pendingShow = DispatchWorkItem { XCTFail("retired hover") }
        }
    }

    func event(_ type: NSEvent.EventType, index: Int) throws -> NSEvent {
        window.contentView?.layoutSubtreeIfNeeded()
        let layout = icons.metrics.baseLayout(icons.items)
        let x = (icons.bounds.width - layout.total) / 2 + layout.centers[index]
        let point = NSPoint(x: x, y: icons.metrics.base / 2)
        return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: icons.convert(point, to: nil), modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
    }

    func finder() throws -> NSMenu {
        XCTAssertFalse(window.isVisible)
        XCTAssertEqual(icons.items.first?.id, TrashMenuConstants.finderID)
        return try XCTUnwrap(icons.menu(for: event(.rightMouseDown, index: 0)))
    }

    func expect(_ pins: [URL], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(window.items, icons.items, file: file, line: line)
        XCTAssertEqual(icons.items.compactMap { $0.pin?.url }, pins, file: file, line: line)
        XCTAssertEqual(icons.items.last?.kind, .trash, file: file, line: line)
        XCTAssertFalse(window.isVisible, file: file, line: line)
    }

    static func submenu(_ menu: NSMenu) throws -> NSMenu {
        menu.update()
        let root = try XCTUnwrap(menu.item(withTitle: PinSetDefaults.title))
        XCTAssertTrue(root.isEnabled && !root.isHidden)
        return try XCTUnwrap(root.submenu)
    }

    static func choose(_ title: String, from menu: NSMenu) throws {
        let list = try submenu(menu)
        let row = try XCTUnwrap(list.item(withTitle: title))
        XCTAssertTrue(row.isEnabled && !row.isHidden)
        XCTAssertNotNil(row.action)
        list.performActionForItem(at: list.index(of: row))
        let updated = try submenu(menu)
        XCTAssertEqual(updated.items.filter { $0.state == .on }.map(\.title), [title])
    }
}

@MainActor
final class PinSetMenuTests: XCTestCase {
    private let fixtures = ToolApplications()
    private let suite = UUID().uuidString

    override func tearDown() {
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        fixtures.clean()
    }

    func testStatusAndTwoFinderMenusShareOrderAndRetirePendingHover() throws {
        _ = NSApplication.shared
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.set(true, forKey: FileTrayConstants.enabledKey)
        defaults.set(true, forKey: LaunchGroupDefaults.enabledKey)
        let store = PinSetStore(defaults: defaults)
        let systemPin = try fixtures.make("系统固定", identifier: "test.system")
        let a = try fixtures.make("笔记", identifier: "test.notes")
        let b = try fixtures.make("编辑器", identifier: "test.edit")
        let left = try PinSetCopy(store, systemPin: systemPin, running: [a])
        let right = try PinSetCopy(store, systemPin: systemPin, running: [a])
        defer { left.host.copiesHidden = true; right.host.copiesHidden = true }
        let app = DockEchoSettings.isolated(defaults, controller: left.host).isolatedHost().app
        let status = app.startCommands()
        defer { app.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
        let originalTitles = try left.finder().items.map(\.title)
        XCTAssertTrue(originalTitles.contains(LaunchGroupDefaults.menuTitle))
        XCTAssertFalse(originalTitles.contains(PinSetDefaults.title))
        XCTAssertTrue(status.item(withTitle: PinSetDefaults.title)?.isHidden == true)
        XCTAssertEqual(right.window.items, right.system)
        store.setEnabled(true)
        store.create()
        let dev = try XCTUnwrap(store.active?.id)
        store.rename(dev, to: "开发")
        store.add(a, to: dev)
        store.add(b, to: dev)
        store.create()
        let review = try XCTUnwrap(store.active?.id)
        store.rename(review, to: "评审")
        store.add(b, to: review)
        let finder1 = try left.finder(), finder2 = try right.finder()
        try PinSetCopy.choose("开发", from: status)
        for copy in [left, right] { copy.expect([a, b]) }
        XCTAssertEqual(try PinSetCopy.submenu(finder2).item(withTitle: "开发")?.state, .on)
        left.icons.mouseMoved(with: try left.event(.mouseMoved, index: 1))
        let pending = try XCTUnwrap(left.preview.pendingShow)
        XCTAssertTrue(left.icons.hovering)
        try PinSetCopy.choose("评审", from: finder2)
        XCTAssertTrue(pending.isCancelled)
        XCTAssertFalse(left.icons.hovering)
        for copy in [left, right] {
            copy.expect([b])
            XCTAssertEqual(copy.window.items.filter(\.runningOnly).map(\.url), [a])
        }
        XCTAssertEqual(try PinSetCopy.submenu(status).item(withTitle: "评审")?.state, .on)
        try PinSetCopy.choose("跟随系统", from: finder1)
        for copy in [left, right] { XCTAssertEqual(copy.window.items, copy.system) }
        try PinSetCopy.choose("开发", from: finder1)
        right.icons.mouseMoved(with: try right.event(.mouseMoved, index: 1))
        let deleting = try XCTUnwrap(right.preview.pendingShow)
        store.delete(dev)
        XCTAssertTrue(deleting.isCancelled)
        XCTAssertNil(try PinSetCopy.submenu(finder1).item(withTitle: "开发"))
        for copy in [left, right] { XCTAssertEqual(copy.window.items, copy.system) }
        store.setEnabled(false)
        XCTAssertEqual(try left.finder().items.map(\.title), originalTitles)
        XCTAssertTrue(status.item(withTitle: PinSetDefaults.title)?.isHidden == true)
        XCTAssertNil(defaults.object(forKey: LaunchGroupDefaults.catalogKey))
    }

    func testTickDropsAReplacedInstallationAndRestoresOnlyTheOriginal() async throws {
        _ = NSApplication.shared
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let store = PinSetStore(defaults: defaults)
        let a = try fixtures.make("甲")
        let b = try fixtures.make("乙", identifier: "test.other")
        let copy = try PinSetCopy(store, systemPin: b, running: [])
        defer { copy.host.copiesHidden = true }
        store.setEnabled(true)
        store.create()
        store.add(a, to: try XCTUnwrap(store.active?.id))
        copy.expect([a])
        let original = try XCTUnwrap(defaults.data(forKey: PinSetDefaults.key))
        let saved = fixtures.root.appendingPathComponent("旧安装")
        try FileManager.default.moveItem(at: a, to: saved)
        _ = try fixtures.make("甲")
        func tick() async {
            let updated = expectation(description: "changed installations")
            let listener = store.changed.sink { if $0 { updated.fulfill() } }
            store.checkInstallations()
            await fulfillment(of: [updated], timeout: 3)
            listener.cancel()
        }
        await tick()
        copy.expect([])
        XCTAssertEqual(store.missing, ["example.synthetic"])
        try FileManager.default.moveItem(at: a, to: fixtures.root.appendingPathComponent("新安装"))
        try FileManager.default.moveItem(at: saved, to: a)
        await tick()
        copy.expect([a])
        XCTAssertTrue(store.missing.isEmpty)
        XCTAssertEqual(defaults.data(forKey: PinSetDefaults.key), original)
    }

    func testProtectionRetiresPrivateSubmenusAndCommandsWithoutChangingTheCatalog() throws {
        _ = NSApplication.shared
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let store = PinSetStore(defaults: defaults)
        let a = try fixtures.make("保密路径/应用")
        let copy = try PinSetCopy(store, systemPin: a, running: [])
        defer { copy.host.copiesHidden = true }
        let settings = DockEchoSettings.isolated(defaults, controller: copy.host)
        let app = settings.isolatedHost().app
        let status = app.startCommands()
        defer { app.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
        store.setEnabled(true)
        store.create()
        let group = try XCTUnwrap(store.active?.id)
        store.rename(group, to: "保密组")
        store.add(a, to: group)
        let bytes = try XCTUnwrap(defaults.data(forKey: PinSetDefaults.key))
        let finder = try copy.finder()
        let roots = try [status, finder].map { try PinSetCopy.submenu($0) }
        let rows = try roots.map { try XCTUnwrap($0.item(withTitle: "保密组")) }
        settings.privacy.presentationProtected = true
        XCTAssertTrue(status.item(withTitle: PinSetDefaults.title)?.isHidden == true)
        XCTAssertNil(status.item(withTitle: PinSetDefaults.title)?.submenu)
        XCTAssertTrue(finder.items.isEmpty)
        for menu in roots { XCTAssertTrue(menu.items.isEmpty) }
        for row in rows {
            XCTAssertEqual(row.title, "")
            XCTAssertNil(row.representedObject)
            XCTAssertNil(row.action)
            XCTAssertNil(row.target)
        }
        store.select(nil)
        store.delete(group)
        store.create()
        XCTAssertEqual(defaults.data(forKey: PinSetDefaults.key), bytes)
        settings.privacy.presentationProtected = false
        XCTAssertTrue(finder.items.isEmpty)
        XCTAssertEqual(try PinSetCopy.submenu(status).item(withTitle: "保密组")?.state, .on)
        XCTAssertEqual(store.selected?.id, group)
        let last = try PinSetCopy.submenu(status)
        let retained = try XCTUnwrap(status.item(withTitle: "Permissions")?.submenu)
        app.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
        XCTAssertTrue(last.items.isEmpty)
        XCTAssertTrue(retained.items.isEmpty)
        XCTAssertEqual(try PinSetCopy.submenu(app.startCommands()).items.filter { $0.title == "保密组" }.count, 1)
    }
}
