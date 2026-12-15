import AppKit
import XCTest
@testable import DockEcho

@MainActor
final class CopyPinOrderTests: XCTestCase {
    func testInsertionUsesPageAndSavedSlotsNotVisibleIndices() throws {
        let f = try SwapFixture()
        defer { f.clean() }
        // 第一个安装丢失，当前页从第四个储存槽开始，前两页及工具集另一端都不能动。
        f.store.select(f.group.id)
        let b = f.group.applications[4]
        f.store.toggleSeparator(before: b, in: f.group)
        f.store.select(f.global.id)
        let page = (1...9).map(f.item)[2..<6]
        let order = try XCTUnwrap(f.store.pinOrder(on: f.key, page: page))
        f.defaults.attempts = 0
        var refreshes = 0
        let listener = f.store.changed.sink { changed in
            XCTAssertTrue(changed)
            refreshes += 1
            let loaded = PinSetStore(defaults: f.defaults)
            XCTAssertEqual(loaded.groups, f.store.groups)
        }
        defer { listener.cancel() }
        func move(_ from: Int, _ before: Int) -> Bool {
            f.store.insert(order, from: from, before: before, on: f.key, page: page)
        }
        for (from, gap) in [(1, 4), (6, 4), (2, 1), (2, 7), (2, 2), (2, 3), (5, 6)] {
            XCTAssertFalse(move(from, gap))
        }
        XCTAssertEqual(f.defaults.attempts, 0)
        f.defaults.rejectWrites = true
        XCTAssertFalse(move(5, 3))
        XCTAssertEqual(f.store.issue, .write)
        XCTAssertEqual(f.store.groups[1].applications, f.group.applications)
        XCTAssertEqual(refreshes, 0)
        f.defaults.rejectWrites = false
        XCTAssertTrue(move(5, 3))
        XCTAssertFalse(move(5, 3), "重复松手")
        var expected = f.group
        expected.separatorBefore = [b.application.identifier]
        let apps = f.group.applications
        expected.applications = [0, 1, 2, 3, 6, 4, 5, 7, 8, 9].map { apps[$0] }
        let reopened = PinSetStore(defaults: try XCTUnwrap(UserDefaults(suiteName: f.suite)))
        XCTAssertEqual(reopened.groups, [f.global, expected])
        XCTAssertEqual(reopened.active, f.global)
        XCTAssertEqual(f.defaults.attempts, 2)
        XCTAssertEqual(refreshes, 1)
    }

    func testRejectsGapsNonPinsRetiredAppsAndProtectedSlots() throws {
        let f = try SwapFixture()
        defer { f.clean() }
        func order(_ items: [DockItem]) -> PinSetStore.CopyPinOrder? {
            f.store.pinOrder(on: f.key, page: items[...])
        }
        let valid = (1...4).map(f.item)
        XCTAssertNotNil(order(valid))
        for slots in [[1], [0, 1], [1, 3], [2, 1], [2, 2]] {
            XCTAssertNil(order(slots.map(f.item)))
        }
        var running = f.item(2)
        running.runningOnly = true
        var recent = f.item(2)
        recent.inRecentSection = true
        let peer = DockItem(id: f.item(2).id, url: f.global.applications[0].url, name: "另一安装",
                            isRunning: false, kind: .app, pin: f.item(2).pin)
        var other = f.item(2)
        other.pin = nil
        for item in [running, recent, peer, other] {
            XCTAssertNil(order([f.item(1), item, f.item(3)]))
        }
        let privacy = PreviewPrivacy(defaults: f.defaults)
        privacy.excludeApp(valid[1].id, true)
        XCTAssertNil(order(valid))
        privacy.excludeApp(valid[1].id, false)
        let request = try XCTUnwrap(order(valid))
        try FileManager.default.moveItem(at: valid[1].url, to: f.apps.root.appendingPathComponent("旧安装"))
        _ = try f.apps.make("应用 3", identifier: valid[1].id)
        XCTAssertFalse(f.store.insert(request, from: 0, before: 4, on: f.key, page: valid[...]))
        XCTAssertEqual(f.defaults.attempts, 0)
    }

    func testStaleOrderCannotOverwriteNewerCatalogOrFollowPage() throws {
        let f = try SwapFixture()
        defer { f.clean() }
        let items = (1...9).map(f.item)
        let page = items[0..<4]
        let request = try XCTUnwrap(f.store.pinOrder(on: f.key, page: page))
        XCTAssertFalse(f.store.insert(request, from: 3, before: 0, on: f.key, page: items[1..<5]))
        XCTAssertFalse(f.store.insert(request, from: 3, before: 0, on: "已断开", page: page))
        DisplayPreferences().save(for: f.key, defaults: f.defaults)
        XCTAssertFalse(f.store.insert(request, from: 3, before: 0, on: f.key, page: page))
        DisplayPreferences(pinSetID: f.group.id).save(for: f.key, defaults: f.defaults)
        f.store.select(f.group.id)
        f.store.select(f.global.id)
        f.defaults.attempts = 0
        XCTAssertFalse(f.store.insert(request, from: 3, before: 0, on: f.key, page: page))
        let fresh = try XCTUnwrap(f.store.pinOrder(on: f.key, page: page))
        let other = PinSetStore(defaults: try XCTUnwrap(UserDefaults(suiteName: f.suite)))
        other.rename(f.group.id, to: "外部修改")
        let newer = f.defaults.data(forKey: PinSetDefaults.key)
        XCTAssertFalse(f.store.insert(fresh, from: 3, before: 0, on: f.key, page: page))
        XCTAssertEqual(f.defaults.data(forKey: PinSetDefaults.key), newer)
        XCTAssertEqual(f.defaults.attempts, 0)
    }
}
