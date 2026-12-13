import XCTest
@testable import DockEcho

private final class ReadOnlyPinDefaults: UserDefaults {
    var writable = true
    override func set(_ value: Any?, forKey key: String) {
        if writable { super.set(value, forKey: key) }
    }
}

@MainActor
final class PinSetStoreTests: XCTestCase {
    private let suite = UUID().uuidString
    private let fixtures = ToolApplications()

    override func tearDown() {
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        fixtures.clean()
    }

    func testDisplayOverrideFollowsIdentityNotNameOrSelectionAcrossRestartAndDeletion() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let store = PinSetStore(defaults: defaults)
        store.setEnabled(true)
        store.create()
        let id = try XCTUnwrap(store.active?.id)
        DisplayPreferences(runningItems: .local, pinSetID: id).save(for: "left", defaults: defaults)
        store.rename(id, to: "开发")
        store.create()
        let other = try XCTUnwrap(store.active)
        let reopened = PinSetStore(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        let left = DisplayPreferences.load(for: "left", defaults: reopened.defaults)
        let right = DisplayPreferences.load(for: "right", defaults: reopened.defaults)
        XCTAssertEqual(left.runningItems, .local)
        XCTAssertEqual(reopened.effective(for: left)?.name, "开发")
        XCTAssertEqual(reopened.effective(for: right), other)
        reopened.select(nil)
        XCTAssertEqual(reopened.effective(for: left)?.id, id)
        XCTAssertNil(reopened.effective(for: right))
        reopened.setEnabled(false)
        XCTAssertNil(reopened.effective(for: left))
        reopened.setEnabled(true)
        XCTAssertEqual(reopened.effective(for: left)?.id, id)
        reopened.select(id)
        reopened.delete(id)
        XCTAssertNil(reopened.overrideGroup(for: left))
        XCTAssertNil(reopened.effective(for: left))
        reopened.create()
        reopened.rename(try XCTUnwrap(reopened.active?.id), to: "开发")
        reopened.select(other.id)
        XCTAssertEqual(reopened.effective(for: left), other)
    }

    func testLegacyOrUnreadablePinChoiceKeepsOtherDisplayPreferences() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let profile = DisplayPreferences(isEnabled: false, orientation: .left, runningItems: .local, hideOnOverlap: true)
        profile.save(for: "A", defaults: defaults)
        let key = DisplayPreferenceConstants.keyPrefix + "A"
        let data = try XCTUnwrap(defaults.data(forKey: key))
        var old = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        XCTAssertNil(old["pinSetID"])
        XCTAssertEqual(DisplayPreferences.load(for: "A", defaults: defaults), profile)
        old["pinSetID"] = "invalid"
        defaults.set(try PropertyListSerialization.data(fromPropertyList: old, format: .binary, options: 0), forKey: key)
        XCTAssertEqual(DisplayPreferences.load(for: "A", defaults: defaults), profile)
    }

    func testEditingAndReopeningTwoGroupsIncludingExplicitSystemAndEmptyGroup() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.set("原设置", forKey: "other")
        let store = PinSetStore(defaults: defaults)
        XCTAssertNil(store.active)
        store.create()
        XCTAssertTrue(store.groups.isEmpty)
        store.setEnabled(true)
        XCTAssertNil(store.active)
        store.create()
        let first = try XCTUnwrap(store.active?.id)
        XCTAssertEqual(store.active?.applications, [])
        store.rename(first, to: " 开发  ")
        let a = try fixtures.make("工具", identifier: "test.a")
        let b = try fixtures.make("预览", identifier: "test.b")
        store.add(a, to: first)
        store.add(b, to: first)
        let last = try XCTUnwrap(store.active?.applications.last)
        store.move(last, in: first, up: true)
        store.move(last, in: first, up: true)
        XCTAssertEqual(store.selected?.applications.map(\.url), [b, a])
        store.create()
        let second = try XCTUnwrap(store.active?.id)
        for name in ["  ", "开发", "跟随系统", "两\n行", String(repeating: "a", count: PinSetDefaults.nameLimit + 1)] {
            store.rename(second, to: name)
            XCTAssertEqual(store.issue, .invalidName)
        }
        store.rename(second, to: "评审")
        store.add(a, to: first)
        store.delete(first)
        XCTAssertEqual(store.active?.applications, [])
        store.select(first)
        let restored = PinSetStore(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        XCTAssertEqual(restored.groups, store.groups)
        XCTAssertEqual(restored.active?.name, "开发")
        restored.setEnabled(false)
        XCTAssertNil(restored.active)
        restored.setEnabled(true)
        XCTAssertEqual(restored.active?.applications.map(\.url), [b, a])
        restored.move(last, in: first, up: false)
        XCTAssertEqual(restored.active?.applications.map(\.url), [a, b])
        restored.remove(last, from: first)
        XCTAssertEqual(restored.active?.applications.map(\.url), [a])
        restored.select(nil)
        XCTAssertNil(PinSetStore(defaults: defaults).active)
        restored.select(second)
        restored.delete(second)
        XCTAssertNil(restored.active)
        XCTAssertEqual(restored.groups.map(\.id), [first])
        restored.select(first)
        restored.delete(first)
        XCTAssertTrue(PinSetStore(defaults: defaults).groups.isEmpty)
        XCTAssertEqual(defaults.string(forKey: "other"), "原设置")
        XCTAssertTrue(FileManager.default.fileExists(atPath: a.path))
    }

    func testExactInstallationsAndStaleExecutablesAreNotRebound() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let store = PinSetStore(defaults: defaults)
        store.setEnabled(true)
        store.create()
        let id = try XCTUnwrap(store.selected?.id)
        let first = try fixtures.make("甲/同名")
        let peer = try fixtures.make("乙/同名")
        for bad in [fixtures.root, TrashMenuConstants.finderURL, URL(string: "https://example.invalid/A.app")!] {
            store.add(bad, to: id)
            XCTAssertEqual(store.issue, .application)
        }
        store.add(first, to: id)
        for duplicate in [first, peer] {
            store.add(duplicate, to: id)
            XCTAssertEqual(store.issue, .duplicate)
        }
        XCTAssertEqual(store.selected?.applications.map(\.url), [first])
        store.create()
        let second = try XCTUnwrap(store.selected?.id)
        store.add(peer, to: second)
        let app = try XCTUnwrap(store.selected?.applications.first)
        XCTAssertTrue(app.isInstalledApp)
        let file = peer.appendingPathComponent("Contents/MacOS/Sample")
        try FileManager.default.moveItem(at: file, to: fixtures.root.appendingPathComponent("旧主程序"))
        _ = try fixtures.make("乙/同名")
        XCTAssertFalse(app.isInstalledApp)
        XCTAssertEqual(PinSetStore(defaults: defaults).missing, ["example.synthetic"])
        store.select(id)
        XCTAssertTrue(store.missing.isEmpty)
        try FileManager.default.moveItem(at: first, to: fixtures.root.appendingPathComponent("原件"))
        _ = try fixtures.make("甲/同名")
        let damaged = PinSetStore(defaults: defaults)
        XCTAssertEqual(damaged.missing, ["example.synthetic"])
        XCTAssertEqual(damaged.selected?.applications.map(\.url), [first])
        damaged.remove(try XCTUnwrap(damaged.selected?.applications.first), from: id)
        damaged.add(first, to: id)
        XCTAssertTrue(damaged.missing.isEmpty)
    }

    func testRejectedWritesDoNotPublishAndUnreadableOrChangedBytesSurvive() throws {
        let defaults = try XCTUnwrap(ReadOnlyPinDefaults(suiteName: suite))
        let key = PinSetDefaults.key
        let store = PinSetStore(defaults: defaults)
        store.setEnabled(true)
        store.create()
        let old = try XCTUnwrap(defaults.data(forKey: key))
        var changes = [Bool]()
        let subscription = store.changed.sink { changes.append($0) }
        defer { subscription.cancel() }
        defaults.writable = false
        store.select(nil)
        XCTAssertNotNil(store.active)
        XCTAssertEqual(store.issue, .write)
        XCTAssertEqual(defaults.data(forKey: key), old)
        XCTAssertTrue(changes.isEmpty)
        defaults.writable = true
        store.select(nil)
        XCTAssertEqual(changes, [true])
        let corrupt = Data("broken".utf8)
        defaults.set(corrupt, forKey: key)
        store.create()
        XCTAssertEqual(store.issue, .write)
        XCTAssertNil(store.active)
        let bad = PinSetStore(defaults: defaults)
        XCTAssertEqual(bad.issue, .damaged)
        bad.setEnabled(true)
        bad.create()
        XCTAssertEqual(defaults.data(forKey: key), corrupt)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: old) as? [String: Any])
        json["selection"] = UUID().uuidString
        defaults.set(try JSONSerialization.data(withJSONObject: json), forKey: key)
        XCTAssertEqual(PinSetStore(defaults: defaults).issue, .damaged)
    }
}
