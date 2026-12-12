import AppKit
import XCTest
@testable import DockEcho

@MainActor
final class LaunchGroupStoreTests: XCTestCase {
    private let apps = ToolApplications()
    private let suite = "groups." + UUID().uuidString
    private var defaults: UserDefaults { UserDefaults(suiteName: suite)! }

    override func tearDown() {
        MainActor.assumeIsolated {
            apps.clean()
            defaults.removePersistentDomain(forName: suite)
        }
    }

    private func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.03)) }

    func testCreateRenameSelectDeleteAndColdReloadDoNotOpenOrAlterPins() throws {
        let prefs = defaults
        let key = ProjectMenuPreference.pinsPrefix + TrashMenuConstants.finderID
        prefs.set(["/fixture"], forKey: key)
        let never: ApplicationTarget.Submit = { _, _, _, _ in XCTFail("Not requested") }
        let store = LaunchGroupStore(defaults: prefs, submit: never)
        store.create()
        XCTAssertTrue(store.groups.isEmpty)
        prefs.set(true, forKey: LaunchGroupDefaults.enabledKey)
        store.create()
        let first = try XCTUnwrap(store.selected)
        let long = String(repeating: "同名项目 ", count: 24) + "甲"
        XCTAssertTrue(store.rename(first.id, to: long + "  "))
        let app = try apps.make("工具")
        let target = try LaunchTarget(.application, url: app)
        try store.add(target, to: first.id)
        XCTAssertThrowsError(try store.add(target, to: first.id))
        let item = try XCTUnwrap(store.selected?.entries.first)
        store.setChecked(false, for: item.id)
        store.create()
        let second = try XCTUnwrap(store.selected)
        XCTAssertFalse(store.rename(second.id, to: long))
        XCTAssertFalse(store.rename(second.id, to: "\n "))
        XCTAssertNotEqual(second.id, first.id)
        XCTAssertTrue(store.selected!.entries.isEmpty)
        store.open(.single(item.id), in: first.id)
        store.select(first.id)
        let restored = LaunchGroupStore(defaults: defaults, submit: never)
        XCTAssertEqual(restored.selected?.name, long)
        XCTAssertEqual(restored.groups, store.groups)
        XCTAssertEqual(restored.candidates(.checked), [])
        XCTAssertEqual(restored.candidates(.single(item.id)).first?.target, target)
        prefs.set(false, forKey: LaunchGroupDefaults.enabledKey)
        restored.open(.single(item.id), in: first.id)
        prefs.set(true, forKey: LaunchGroupDefaults.enabledKey)
        restored.remove(item.id)
        restored.delete(first.id)
        XCTAssertEqual(LaunchGroupStore(defaults: defaults).selected, second)
        restored.delete(second.id)
        XCTAssertTrue(LaunchGroupStore(defaults: defaults).groups.isEmpty)
        XCTAssertEqual(prefs.stringArray(forKey: key), ["/fixture"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: app.path))
    }

    func testOnlyFailuresRetryAndOnlyExplicitSingleCanOpenUnchecked() throws {
        let prefs = defaults
        prefs.set(true, forKey: LaunchGroupDefaults.enabledKey)
        var requests: [URL] = []
        let store = LaunchGroupStore(defaults: prefs) { _, app, _, reply in
            requests.append(app)
            reply(app, requests.count == 2 ? "wrong" : "example.synthetic", nil)
        }
        store.create()
        let id = try XCTUnwrap(store.selected?.id)
        let apps = try ["甲/同名", "乙/同名", "关闭"].map { try self.apps.make($0) }
        for app in apps { try store.add(LaunchTarget(.application, url: app), to: id) }
        let entries = try XCTUnwrap(store.selected?.entries)
        store.setChecked(false, for: entries[2].id)
        store.open(.checked, in: id)
        store.open(.checked, in: id)
        settle()
        store.open(.checked, in: id)
        XCTAssertEqual(requests, Array(apps.prefix(2)))
        XCTAssertEqual(store.status[entries[0].id], .confirmed)
        XCTAssertEqual(store.status[entries[1].id], .failed(.failed))
        XCTAssertEqual(store.candidates(.retry).map(\.id), [entries[1].id])
        store.setChecked(false, for: entries[1].id)
        store.open(.retry, in: id)
        XCTAssertEqual(requests.count, 2)
        store.setChecked(true, for: entries[1].id)
        store.open(.retry, in: id)
        settle()
        XCTAssertTrue(store.candidates(.retry).isEmpty)
        store.open(.single(entries[2].id), in: id)
        settle()
        XCTAssertEqual(requests, [apps[0], apps[1], apps[1], apps[2]])
        XCTAssertEqual(store.status[entries[2].id], .confirmed)
        XCTAssertEqual(store.candidates(.checked).count, 2)
    }

    func testChangingReceiverDoesNotAcceptAReplacementDocumentOrStaleReply() throws {
        let prefs = defaults
        prefs.set(true, forKey: LaunchGroupDefaults.enabledKey)
        let first = try apps.make("甲/同名"), second = try apps.make("乙/同名")
        let file = apps.root.appendingPathComponent("本地.txt")
        try Data().write(to: file)
        var deliveries: [URL] = []
        var replies: [(URL?, String?, Error?) -> Void] = []
        let store = LaunchGroupStore(defaults: prefs) { _, app, _, reply in
            deliveries.append(app)
            replies.append(reply)
        }
        store.create()
        let id = try XCTUnwrap(store.selected?.id)
        try store.add(LaunchTarget(.file, url: file, openWith: first), to: id)
        let item = try XCTUnwrap(store.selected?.entries.first)
        store.open(.checked, in: id)
        store.open(.single(item.id), in: id)
        XCTAssertEqual(deliveries, [first])
        try store.changeApplication(for: item.id, to: second)
        store.open(.single(item.id), in: id)
        XCTAssertEqual(deliveries, [first, second])
        store.create()
        replies[1](first, "example.synthetic", nil)
        replies[0](first, "example.synthetic", nil)
        replies[1](second, "example.synthetic", nil)
        settle()
        XCTAssertTrue(store.candidates(.retry).isEmpty)
        store.select(id)
        XCTAssertEqual(store.status[item.id], .failed(.failed))
        XCTAssertEqual(store.candidates(.retry).first?.target.application.url, second)
        try FileManager.default.moveItem(at: file, to: apps.root.appendingPathComponent("旧"))
        try Data().write(to: file)
        XCTAssertThrowsError(try store.changeApplication(for: item.id, to: first))
        store.open(.retry, in: id)
        settle()
        XCTAssertEqual(store.status[item.id], .failed(.resource))
        XCTAssertEqual(deliveries.count, 2)
        store.delete(id)
        XCTAssertTrue(store.status.isEmpty)
    }

    func testUnreadableCatalogCannotBeAccidentallyOverwritten() {
        let prefs = defaults
        prefs.set(true, forKey: LaunchGroupDefaults.enabledKey)
        prefs.set(Data([1]), forKey: LaunchGroupDefaults.catalogKey)
        let store = LaunchGroupStore(defaults: prefs)
        XCTAssertTrue(store.unreadable)
        store.create()
        XCTAssertTrue(store.groups.isEmpty)
        XCTAssertEqual(prefs.data(forKey: LaunchGroupDefaults.catalogKey), Data([1]))
    }
}
