import AppKit
import XCTest
@testable import DockEcho

final class SwapDefaults: UserDefaults {
    var attempts = 0
    var rejectWrites = false

    override func set(_ value: Any?, forKey key: String) {
        if key == PinSetDefaults.key {
            attempts += 1
            if rejectWrites { return }
        }
        super.set(value, forKey: key)
    }
}

@MainActor
struct SwapFixture {
    let suite = UUID().uuidString
    let apps = ToolApplications()
    let defaults: SwapDefaults
    let key: String
    let store: PinSetStore
    let global: PinSet
    let group: PinSet

    init() throws {
        _ = NSApplication.shared
        defaults = try XCTUnwrap(SwapDefaults(suiteName: suite))
        key = ScreenGeometry.displayKey(try XCTUnwrap(NSScreen.screens.first))
        store = PinSetStore(defaults: defaults)
        store.setEnabled(true)
        store.create()
        let a = try XCTUnwrap(store.selected?.id)
        store.add(try apps.make("甲/工具", identifier: "test.2"), to: a)
        global = try XCTUnwrap(store.selected)
        store.create()
        let b = try XCTUnwrap(store.selected?.id)
        store.rename(b, to: "开发")
        for slot in 1...10 {
            let name = slot == 2 ? "乙/工具" : "应用 \(slot)"
            store.add(try apps.make(name, identifier: "test.\(slot)"), to: b)
        }
        group = try XCTUnwrap(store.selected)
        store.select(a)
        DisplayPreferences(pinSetID: b).save(for: key, defaults: defaults)
        defaults.set(true, forKey: CopyPinSwapDefaults.enabled)
        try FileManager.default.moveItem(at: group.applications[0].url, to: apps.root.appendingPathComponent("旧包"))
        defaults.attempts = 0
    }

    func item(_ index: Int) -> DockItem {
        let pin = group.applications[index]
        return DockItem(id: pin.application.identifier, url: pin.url, name: pin.url.lastPathComponent,
                        isRunning: false, kind: .app, pin: pin)
    }

    func clean() {
        defaults.removePersistentDomain(forName: suite)
        apps.clean()
    }
}

@MainActor
final class CopyPinSwapStoreTests: XCTestCase {
    func testOnlyTwoSavedSlotsChangeAndReadbackPrecedesRefresh() throws {
        let f = try SwapFixture()
        defer { f.clean() }
        let pin = try XCTUnwrap(f.store.copyPinSwap(for: f.item(1), on: f.key))
        XCTAssertEqual(pin.source, 1)
        XCTAssertEqual(pin.targets, 0..<9)
        XCTAssertEqual(pin.group, f.group)
        for index in [-1, 0, 1, 9, 10] { XCTAssertFalse(f.store.swap(pin, with: index)) }
        XCTAssertEqual(f.defaults.attempts, 0)
        var expected = f.group
        expected.applications.swapAt(1, 7)
        var refreshes = 0
        let reopened = try XCTUnwrap(UserDefaults(suiteName: f.suite))
        let observer = f.store.changed.sink { reload in
            XCTAssertTrue(reload)
            refreshes += 1
            let persisted = PinSetStore(defaults: reopened)
            XCTAssertEqual(persisted.groups, [f.global, expected])
            XCTAssertEqual(persisted.active, f.global)
        }
        defer { observer.cancel() }
        f.defaults.rejectWrites = true
        XCTAssertFalse(f.store.swap(pin, with: 7))
        XCTAssertEqual(f.store.issue, .write)
        XCTAssertEqual(f.store.groups, [f.global, f.group])
        XCTAssertEqual(refreshes, 0)
        f.defaults.rejectWrites = false
        XCTAssertTrue(f.store.swap(pin, with: 7))
        XCTAssertFalse(f.store.swap(pin, with: 7))
        XCTAssertEqual(f.defaults.attempts, 2)
        XCTAssertEqual(refreshes, 1)
        XCTAssertEqual(f.store.groups, [f.global, expected])
        XCTAssertEqual(DisplayPreferences.load(for: f.key, defaults: reopened).pinSetID, f.group.id)
    }

    func testExactSourceIdentityAndOnlyTheDestinationIsLimited() throws {
        let f = try SwapFixture()
        defer { f.clean() }
        let source = f.item(9)
        let peer = try XCTUnwrap(f.global.applications.first)
        let wrong = DockItem(id: peer.application.identifier, url: peer.url, name: "工具",
                             isRunning: true, kind: .app, pin: peer)
        XCTAssertNil(f.store.copyPinSwap(for: wrong, on: f.key))
        XCTAssertNil(f.store.copyPinSwap(for: f.item(0), on: f.key))
        XCTAssertNil(f.store.copyPinSwap(for: source, on: "断开"))
        let pin = try XCTUnwrap(f.store.copyPinSwap(for: source, on: f.key))
        XCTAssertEqual(pin.source, 9)
        XCTAssertTrue(pin.canChoose(1))
        f.defaults.set(true, forKey: CopyPinSwapDefaults.wholeSet)
        XCTAssertFalse(f.store.swap(pin, with: 1))
        let whole = try XCTUnwrap(f.store.copyPinSwap(for: f.item(1), on: f.key))
        XCTAssertEqual(whole.targets, 0..<10)
        XCTAssertTrue(whole.canChoose(9))
        let current = f.group.applications[9]
        try FileManager.default.moveItem(at: current.url, to: f.apps.root.appendingPathComponent("原件"))
        _ = try f.apps.make("应用 10", identifier: current.application.identifier)
        XCTAssertFalse(f.store.swap(whole, with: 9))
        XCTAssertNil(f.store.copyPinSwap(for: source, on: f.key))
        XCTAssertEqual(f.defaults.attempts, 0)
    }

    func testPrivacyScopeChoiceAndConcurrentUpdatesFailClosed() throws {
        let f = try SwapFixture()
        defer { f.clean() }
        let item = f.item(1)
        let pin = try XCTUnwrap(f.store.copyPinSwap(for: item, on: f.key))
        let privacy = PreviewPrivacy(defaults: f.defaults)
        func denied(line: UInt = #line) {
            XCTAssertFalse(f.store.swap(pin, with: 7), line: line)
            XCTAssertEqual(f.defaults.attempts, 0, line: line)
        }
        f.defaults.set(false, forKey: CopyPinSwapDefaults.enabled)
        denied()
        f.defaults.set(true, forKey: CopyPinSwapDefaults.enabled)
        privacy.excludeApp(f.item(7).id, true)
        denied()
        let limited = try XCTUnwrap(f.store.copyPinSwap(for: item, on: f.key))
        XCTAssertFalse(f.store.swap(limited, with: 7))
        privacy.excludeApp(f.item(7).id, false)
        privacy.excludeApp(item.id, true)
        denied()
        privacy.excludeApp(item.id, false)
        privacy.excludeDisplay(f.key, true)
        denied()
        privacy.excludeDisplay(f.key, false)
        privacy.presentationProtected = true
        denied()
        privacy.presentationProtected = false
        privacy.paused = true
        denied()
        privacy.paused = false
        let newer = PinSetStore(defaults: try XCTUnwrap(UserDefaults(suiteName: f.suite)))
        newer.select(f.group.id)
        denied()
        DisplayPreferences().save(for: f.key, defaults: f.defaults)
        XCTAssertNotNil(newer.copyPinSwap(for: item, on: f.key))
        DisplayPreferences(pinSetID: UUID()).save(for: f.key, defaults: f.defaults)
        XCTAssertNil(newer.copyPinSwap(for: item, on: f.key))
        let invalid: [String: Any] = ["isEnabled": true, "pinSetID": "无效"]
        f.defaults.set(try PropertyListSerialization.data(fromPropertyList: invalid, format: .binary, options: 0),
                       forKey: DisplayPreferenceConstants.keyPrefix + f.key)
        XCTAssertNil(newer.copyPinSwap(for: item, on: f.key))
        XCTAssertEqual(f.defaults.attempts, 0)
    }
}
