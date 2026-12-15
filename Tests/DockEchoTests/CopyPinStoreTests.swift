import AppKit
import XCTest
@testable import DockEcho

@MainActor
final class CopyPinStoreTests: XCTestCase {
    private let suite = UUID().uuidString
    private let apps = ToolApplications()

    override func tearDown() {
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        apps.clean()
    }

    private func setupStore() throws -> (PinSetStore, String) {
        _ = NSApplication.shared
        let key = ScreenGeometry.displayKey(try XCTUnwrap(NSScreen.screens.first))
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let store = PinSetStore(defaults: defaults)
        store.setEnabled(true)
        store.create()
        defaults.set(true, forKey: CopyPinDefaults.enabled)
        return (store, key)
    }

    private func item(_ url: URL, running: Bool = true) -> DockItem {
        DockItem(id: DockModel.appID(for: url), url: url, name: "工具", isRunning: running,
                 kind: .app, runningOnly: running)
    }

    func testAppendToOverridePreservesMissingSlotAndPublishesOnceAfterReadback() throws {
        let (store, key) = try setupStore()
        let a = try XCTUnwrap(store.active?.id)
        let peer = try apps.make("甲/工具")
        let target = try apps.make("乙/工具")
        let missing = try apps.make("缺失", identifier: "test.missing")
        let first = try apps.make("常用", identifier: "test.first")
        store.add(peer, to: a)
        store.create()
        let b = try XCTUnwrap(store.active?.id)
        store.add(missing, to: b)
        store.add(first, to: b)
        store.select(a)
        try FileManager.default.moveItem(at: missing, to: apps.root.appendingPathComponent("原件"))
        let display = DisplayPreferences(pinSetID: b)
        display.save(for: key, defaults: store.defaults)
        let copy = try PinSetCopy(store, systemPin: peer, running: [target])
        defer { copy.host.copiesHidden = true }
        copy.expect([first])
        var slots = [URL]()
        copy.host.activateItem = { item, _ in slots.append(item.url) }
        func openFirstTwo() {
            for index in 0..<2 { copy.host.activatePin(at: index, on: copy.window.displayID) }
        }
        openFirstTwo()
        let persisted = try XCTUnwrap(UserDefaults(suiteName: suite))
        var changes = 0
        let observer = store.changed.sink { redraw in
            changes += 1
            XCTAssertTrue(redraw)
            let disk = PinSetStore(defaults: persisted)
            XCTAssertEqual(disk.active?.id, a)
            XCTAssertEqual(disk.groups, store.groups)
            XCTAssertEqual(disk.effective(for: display)?.applications.map(\.url), [missing, first, target])
        }
        defer { observer.cancel() }
        let request = try XCTUnwrap(store.copyPin(for: item(target), on: key))
        XCTAssertEqual(request.group.id, b)
        store.append(request)
        store.append(request)
        XCTAssertEqual(changes, 1)
        XCTAssertEqual(store.active?.applications.map(\.url), [peer])
        copy.expect([first, target])
        openFirstTwo()
        copy.host.activatePin(at: 2, on: copy.window.displayID)
        XCTAssertEqual(slots, [first, first, target])
        for url in [target, peer] { XCTAssertNil(store.copyPin(for: item(url), on: key)) }
    }

    func testRecheckSettingsPrivacyDuplicateAndExactExecutable() throws {
        let (store, key) = try setupStore()
        let app = try apps.make("工具")
        let current = item(app)
        let request = try XCTUnwrap(store.copyPin(for: current, on: key))
        let defaults = store.defaults
        XCTAssertNil(store.copyPin(for: current, on: "disconnected"))
        XCTAssertNil(store.copyPin(for: item(TrashMenuConstants.finderURL), on: key))
        XCTAssertNil(store.copyPin(for: item(app, running: false), on: key))
        var recent = item(app, running: false)
        recent.inRecentSection = true
        XCTAssertNil(store.copyPin(for: recent, on: key))
        defaults.set(true, forKey: CopyPinDefaults.includeRecent)
        XCTAssertNil(store.copyPin(for: item(app, running: false), on: key))
        let oldRecent = try XCTUnwrap(store.copyPin(for: recent, on: key))
        DisplayPreferences(recentApps: .hidden).save(for: key, defaults: defaults)
        XCTAssertNil(store.copyPin(for: recent, on: key))
        XCTAssertNotNil(store.copyPin(for: current, on: key))
        store.append(oldRecent)
        XCTAssertEqual(store.active?.applications, [])
        DisplayPreferences().save(for: key, defaults: defaults)
        func denied() {
            XCTAssertNil(store.copyPin(for: current, on: key))
            store.append(request)
            XCTAssertEqual(store.active?.applications, [])
        }
        defaults.set(false, forKey: CopyPinDefaults.enabled)
        denied()
        defaults.set(true, forKey: CopyPinDefaults.enabled)
        DisplayPreferences(isEnabled: false).save(for: key, defaults: defaults)
        denied()
        DisplayPreferences(runningItems: .hidden).save(for: key, defaults: defaults)
        denied()
        XCTAssertNotNil(store.copyPin(for: recent, on: key))
        DisplayPreferences().save(for: key, defaults: defaults)
        let privacy = PreviewPrivacy(defaults: defaults)
        privacy.excludeApp(current.id, true)
        denied()
        privacy.excludeApp(current.id, false)
        privacy.excludeDisplay(key, true)
        denied()
        privacy.excludeDisplay(key, false)
        privacy.paused = true
        denied()
        privacy.paused = false
        privacy.presentationProtected = true
        denied()
        privacy.presentationProtected = false
        let binary = app.appendingPathComponent("Contents/MacOS/Sample")
        try FileManager.default.moveItem(at: binary, to: apps.root.appendingPathComponent("旧程序"))
        denied()
        _ = try apps.make("工具")
        let replacement = try XCTUnwrap(store.copyPin(for: current, on: key))
        XCTAssertNotEqual(request.target, replacement.target)
        store.append(request)
        XCTAssertEqual(store.active?.applications, [])
        store.append(replacement)
        XCTAssertEqual(store.active?.applications, [replacement.target])
    }

    func testNoSystemTargetAndNoStaleMenuOrConcurrentOverwrite() throws {
        let (store, key) = try setupStore()
        let app = item(try apps.make("应用"))
        let request = try XCTUnwrap(store.copyPin(for: app, on: key))
        store.select(nil)
        XCTAssertNil(store.copyPin(for: app, on: key))
        store.append(request)
        XCTAssertNil(store.active)
        store.create()
        store.append(request)
        XCTAssertEqual(store.groups.map(\.applications), [[], []])
        store.rename(request.group.id, to: "另一个名称")
        store.select(request.group.id)
        store.append(request)
        XCTAssertEqual(store.active?.applications, [])
        let current = try XCTUnwrap(store.copyPin(for: app, on: key))
        let bytes = Data("newer".utf8)
        store.defaults.set(bytes, forKey: PinSetDefaults.key)
        let observer = store.changed.sink { _ in XCTFail("Unexpected reload") }
        defer { observer.cancel() }
        store.append(current)
        XCTAssertEqual(store.issue, .write)
        XCTAssertEqual(store.active?.applications, [])
        XCTAssertEqual(store.defaults.data(forKey: PinSetDefaults.key), bytes)
    }
}
