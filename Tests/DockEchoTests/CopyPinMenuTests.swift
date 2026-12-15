import AppKit
import XCTest
@testable import DockEcho

@MainActor
final class CopyPinMenuTests: XCTestCase {
    private let suite = UUID().uuidString
    private let apps = ToolApplications()

    override func tearDown() {
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        apps.clean()
    }

    private func fixture(_ app: URL, running: @escaping () -> Bool = { false }) throws -> PinSetCopy {
        _ = NSApplication.shared
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let store = PinSetStore(defaults: defaults)
        store.setEnabled(true)
        store.create()
        store.rename(try XCTUnwrap(store.active?.id), to: "开发")
        let copy = try PinSetCopy(store, systemPin: app, running: [])
        copy.host.buildItems = { settings, _, defaults, fixed in
            let urls = running() ? [app] : []
            return DockModel.items(settings: settings, urls: urls, runningIDs: Set(urls.map(DockModel.appID)),
                                   defaults: defaults, fixed: fixed) { key in
                key == "recent-apps" ? [["tile-data": ["file-data": ["_CFURLString": app.absoluteString]]]] : []
            }
        }
        copy.host.applyDockSnapshot(DockSettings())
        return copy
    }

    private func menu(_ copy: PinSetCopy, _ app: URL) throws -> NSMenu {
        let index = try XCTUnwrap(copy.icons.items.firstIndex { $0.url == app })
        let event = try copy.event(.rightMouseDown, index: index)
        let menu = try XCTUnwrap(copy.icons.menu(for: event))
        menu.update()
        return menu
    }

    private func command(_ menu: NSMenu) -> NSMenuItem? {
        menu.items.first { $0.title.hasPrefix("固定到「") }
    }

    func testNativeRecentMenuRequiresTwoSwitchesAndNeverOffersPinnedOrSystemItems() throws {
        let target = try apps.make("工具")
        let copy = try fixture(target)
        defer { copy.host.copiesHidden = true }
        let store = copy.host.panels.pinSets
        XCTAssertNil(command(try menu(copy, target)))
        store.defaults.set(true, forKey: CopyPinDefaults.enabled)
        XCTAssertNil(command(try menu(copy, target)))
        store.defaults.set(true, forKey: CopyPinDefaults.includeRecent)
        let id = try XCTUnwrap(store.active?.id)
        store.select(nil)
        XCTAssertNil(command(try menu(copy, target)))
        store.select(id)
        XCTAssertNil(command(try copy.finder()))
        let screen = try XCTUnwrap(NSScreen.screens.first)
        copy.window.update(items: copy.window.items, settings: DockSettings(magnification: true), on: screen,
                           style: DockStyle(reduceMotion: true))
        XCTAssertFalse(copy.icons.metrics.settings.magnification)
        XCTAssertFalse(copy.icons.metrics.settings.launchAnimation)
        let list = try menu(copy, target)
        let row = try XCTUnwrap(command(list))
        XCTAssertEqual(row.title, "固定到「开发」（共用此组的屏幕同步）")
        XCTAssertTrue(row.isEnabled && !row.isHidden)
        XCTAssertNotNil(list.item(withTitle: "Open"))
        XCTAssertNotNil(list.item(withTitle: "Show in Finder"))
        list.performActionForItem(at: list.index(of: row))
        copy.expect([target])
        XCTAssertNil(command(try menu(copy, target)))
        XCTAssertEqual(PinSetStore(defaults: store.defaults).active?.applications.map(\.url), [target])
    }

    func testSupersededMenuCannotRebindAfterSwitchDisableProtectionOrReplacement() throws {
        let target = try apps.make("工具")
        let copy = try fixture(target)
        defer { copy.host.copiesHidden = true }
        let store = copy.host.panels.pinSets
        let defaults = store.defaults
        let key = ScreenGeometry.displayKey(try XCTUnwrap(NSScreen.screens.first))
        let a = try XCTUnwrap(store.active?.id)
        store.create()
        let b = try XCTUnwrap(store.active?.id)
        let long = String(repeating: "研发团队·", count: 20)
        store.rename(b, to: long)
        store.select(a)
        let profile = DisplayPreferences(pinSetID: b)
        profile.save(for: key, defaults: defaults)
        defaults.set(true, forKey: CopyPinDefaults.enabled)
        defaults.set(true, forKey: CopyPinDefaults.includeRecent)
        func stale(line: UInt = #line, _ change: () throws -> Void) throws {
            let list = try menu(copy, target)
            let row = try XCTUnwrap(command(list))
            XCTAssertEqual(row.toolTip, long)
            XCTAssertLessThan(row.title.count, long.count)
            let action = try XCTUnwrap(row.action)
            let receiver = try XCTUnwrap(row.target)
            try change()
            // Deliver even a retained action after the original menu has been retired.
            NSApp.sendAction(action, to: receiver, from: row)
            XCTAssertEqual(store.groups.map(\.applications), [[], []], line: line)
            XCTAssertEqual(store.active?.id, a)
            withExtendedLifetime(list) {}
        }
        try stale {
            DisplayPreferences().save(for: key, defaults: defaults)
            profile.save(for: key, defaults: defaults)
        }
        try stale { store.setEnabled(false); store.setEnabled(true) }
        for option in [CopyPinDefaults.enabled, CopyPinDefaults.includeRecent] {
            try stale { defaults.set(false, forKey: option); defaults.set(true, forKey: option) }
        }
        let privacy = PreviewPrivacy(defaults: defaults)
        let appID = DockModel.appID(for: target)
        try stale { privacy.excludeApp(appID, true); privacy.excludeApp(appID, false) }
        try stale { _ = try copy.finder() }
        try stale {
            copy.host.applyDockSnapshot(DockSettings(showRecents: false))
            XCTAssertFalse(copy.window.items.contains { $0.id == appID })
            copy.host.applyDockSnapshot(DockSettings())
            XCTAssertTrue(copy.window.items.contains { $0.id == appID })
        }
        try stale {
            try FileManager.default.moveItem(at: target, to: apps.root.appendingPathComponent("旧包"))
            _ = try apps.make("工具")
        }
        let list = try menu(copy, target)
        let row = try XCTUnwrap(command(list))
        let action = try XCTUnwrap(row.action)
        let receiver = try XCTUnwrap(row.target)
        privacy.presentationProtected = true
        XCTAssertTrue(list.items.isEmpty)
        XCTAssertNil(row.representedObject)
        XCTAssertNil(row.toolTip)
        XCTAssertTrue(row.title.isEmpty)
        XCTAssertNil(command(try menu(copy, target)))
        privacy.presentationProtected = false
        NSApp.sendAction(action, to: receiver, from: row)
        XCTAssertEqual(store.groups.map(\.applications), [[], []])
    }

    func testNoActionForExitedRunningProcessOrMissingExecutable() throws {
        let target = try apps.make("工具")
        let copy = try fixture(target)
        defer { copy.host.copiesHidden = true }
        let store = copy.host.panels.pinSets
        store.defaults.set(true, forKey: CopyPinDefaults.enabled)
        store.defaults.set(true, forKey: CopyPinDefaults.includeRecent)
        let running = try PinSetCopy(store, systemPin: target, running: [target])
        defer { running.host.copiesHidden = true }
        XCTAssertTrue(running.icons.items.contains(where: \.runningOnly))
        XCTAssertNil(command(try menu(running, target)))
        try FileManager.default.moveItem(at: target.appendingPathComponent("Contents/MacOS/Sample"),
                                         to: apps.root.appendingPathComponent("旧程序"))
        XCTAssertNil(command(try menu(copy, target)))
    }

    func testRemovingRecentsRetiresTheWholeMenuEvenWithoutPaging() throws {
        let target = try apps.make("工具")
        let copy = try fixture(target)
        defer { copy.host.copiesHidden = true }
        let list = try menu(copy, target)
        let open = try XCTUnwrap(list.item(withTitle: "Open"))
        XCTAssertFalse(copy.icons.pages.overflows)
        XCTAssertNotNil(open.representedObject)
        copy.host.applyDockSnapshot(DockSettings(showRecents: false))
        XCTAssertTrue(list.items.isEmpty)
        XCTAssertNil(open.representedObject)
        XCTAssertNil(open.action)
    }

    func testHidingOnThisDisplayCancelsThePressAndPinEvenAfterRestoring() throws {
        let target = try apps.make("最近")
        let copy = try fixture(target)
        defer { copy.host.copiesHidden = true }
        copy.host.observeDisplayPreferences()
        let store = copy.host.panels.pinSets
        let display = ScreenGeometry.displayKey(try XCTUnwrap(NSScreen.screens.first))
        store.defaults.set(true, forKey: CopyPinDefaults.enabled)
        store.defaults.set(true, forKey: CopyPinDefaults.includeRecent)
        let list = try menu(copy, target)
        let row = try XCTUnwrap(command(list))
        let index = try XCTUnwrap(copy.icons.items.firstIndex { $0.url == target })
        copy.icons.mouseDown(with: try copy.event(.leftMouseDown, index: index))
        XCTAssertTrue(copy.icons.mouseShortcuts.isPressed)
        DisplayPreferences(recentApps: .hidden).save(for: display, defaults: store.defaults)
        XCTAssertFalse(copy.icons.items.contains { $0.url == target })
        XCTAssertFalse(copy.icons.mouseShortcuts.isPressed)
        XCTAssertTrue(list.items.isEmpty)
        DisplayPreferences().save(for: display, defaults: store.defaults)
        XCTAssertNil(row.target)
        copy.icons.mouseUp(with: try copy.event(.leftMouseUp, index: index))
        XCTAssertEqual(store.active?.applications, [])
        XCTAssertNotNil(command(try menu(copy, target)))
    }

    func testAppReturningToHiddenHistoryRetiresItsRunningMenuAndPreview() throws {
        let target = try apps.make("最近")
        var running = true
        let copy = try fixture(target) { running }
        defer { copy.host.copiesHidden = true }
        copy.host.observeDisplayPreferences()
        let display = ScreenGeometry.displayKey(try XCTUnwrap(NSScreen.screens.first))
        DisplayPreferences(recentApps: .hidden).save(for: display, defaults: copy.host.defaults)
        XCTAssertEqual(copy.icons.items.filter { $0.url == target }.map(\.runningOnly), [true])
        let list = try menu(copy, target)
        XCTAssertNotNil(list.item(withTitle: "Show"))
        var preview: String?
        copy.host.onHover = { if case .app(let app) = $0 { preview = app.bundleID } }
        copy.host.onDismissPreviews = { preview = nil }
        let index = try XCTUnwrap(copy.icons.items.firstIndex { $0.url == target })
        copy.icons.mouseMoved(with: try copy.event(.mouseMoved, index: index))
        XCTAssertEqual(preview, DockModel.appID(for: target))
        running = false
        copy.host.applyDockSnapshot(DockSettings())
        XCTAssertFalse(copy.icons.items.contains { $0.url == target })
        XCTAssertTrue(list.items.isEmpty)
        XCTAssertNil(preview)
        DisplayPreferences().save(for: display, defaults: copy.host.defaults)
        XCTAssertEqual(copy.icons.items.filter { $0.url == target }.map(\.inRecentSection), [true])

        // 反方向：最近应用启动后离开最近区，不能用旧菜单操作隐藏的运行项。
        DisplayPreferences(runningItems: .hidden).save(for: display, defaults: copy.host.defaults)
        let recentMenu = try menu(copy, target)
        XCTAssertNotNil(recentMenu.item(withTitle: "Open"))
        running = true
        copy.host.applyDockSnapshot(DockSettings())
        XCTAssertEqual(copy.icons.items.map(\.kind), [.app, .separator, .trash])
        XCTAssertTrue(recentMenu.items.isEmpty)
        DisplayPreferences().save(for: display, defaults: copy.host.defaults)
        copy.icons.mouseMoved(with: try copy.event(.mouseMoved, index: index))
        XCTAssertEqual(preview, DockModel.appID(for: target))
        DisplayPreferences(runningItems: .hidden).save(for: display, defaults: copy.host.defaults)
        XCTAssertNil(preview)
    }
}
