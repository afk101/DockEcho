import XCTest
@testable import DockEcho

@MainActor
final class SystemPinImportTests: XCTestCase {
    private let suite = UUID().uuidString
    private let apps = ToolApplications()
    private lazy var defaults = PinSetTestDefaults(suiteName: suite)!
    private var source: [[String: Any]]?
    private var reads = 0

    override func tearDown() {
        apps.clean()
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
    }

    private func fixture() throws -> PinSetStore {
        let store = PinSetStore(defaults: defaults) {
            self.reads += 1
            return self.source
        }
        store.setEnabled(true)
        source = [systemTile(try apps.make("A", identifier: "test.a")), systemTile(try apps.make("B", identifier: "test.b"))]
        return store
    }

    func testConfirmOnceAppendsWithoutSelectingOrRebuildingAndCanEditAfterRestart() throws {
        let store = try fixture()
        store.create()
        let first = try XCTUnwrap(store.selected)
        DisplayPreferences(pinSetID: first.id).save(for: "left", defaults: defaults)
        let key = DisplayPreferenceConstants.keyPrefix + "left"
        let profile = try XCTUnwrap(defaults.data(forKey: key))
        store.create()
        let global = try XCTUnwrap(store.selected)
        store.rename(global.id, to: PinSetDefaults.systemGroup)
        let groups = store.groups
        XCTAssertEqual(reads, 0)
        let draft = PinSetStore.SystemImport(store)
        XCTAssertEqual(draft.name, "系统固定项 2")
        let preview = try XCTUnwrap(draft.preview)
        let old = try XCTUnwrap(defaults.data(forKey: PinSetDefaults.key))
        for name in [" ", first.name, " 跟随系统 ", "一\n二", String(repeating: "长", count: 101)] {
            draft.name = name
            XCTAssertEqual(draft.issue, .invalidName)
            XCTAssertFalse(draft.confirm())
            XCTAssertEqual(defaults.data(forKey: PinSetDefaults.key), old)
        }
        draft.name = "  工作  "
        var notifications = [Bool]()
        let subscription = store.changed.sink { value in
            notifications.append(value)
            XCTAssertFalse(draft.confirm())
        }
        XCTAssertTrue(draft.confirm())
        subscription.cancel()
        draft.name = "另一个名字"
        draft.refresh()
        XCTAssertFalse(draft.confirm())
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(notifications, [false])
        let reopened = PinSetStore(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        XCTAssertEqual(reopened.groups.dropLast(), groups[...])
        XCTAssertEqual(reopened.selected?.id, global.id)
        XCTAssertEqual(reopened.defaults.data(forKey: key), profile)
        XCTAssertEqual(reopened.effective(for: .load(for: "left", defaults: reopened.defaults)), first)
        let group = try XCTUnwrap(reopened.groups.last)
        XCTAssertEqual(group.name, "工作")
        XCTAssertEqual(group.applications, preview.applications)
        XCTAssertTrue(group.separatorBefore.isEmpty)
        reopened.select(group.id)
        reopened.remove(try XCTUnwrap(group.applications.first), from: group.id)
        XCTAssertEqual(reopened.active?.applications, [group.applications[1]])
        XCTAssertEqual(SystemPinPreview(try XCTUnwrap(source)), preview)
    }

    func testCancelAndEmptyOrUnreadableSourceNeverSaveAndRetryNeedsAnotherConfirmation() throws {
        let store = try fixture()
        let old = try XCTUnwrap(defaults.data(forKey: PinSetDefaults.key))
        let pins = source
        let cancelled = PinSetStore.SystemImport(store)
        cancelled.cancel()
        XCTAssertFalse(cancelled.confirm())
        source = nil
        let draft = PinSetStore.SystemImport(store)
        XCTAssertEqual(draft.issue, .systemRead)
        XCTAssertFalse(draft.confirm())
        for entries in [[], [systemTile(TrashMenuConstants.finderURL)]] {
            source = entries
            draft.refresh()
            XCTAssertEqual(draft.issue, .emptyPins)
            XCTAssertFalse(draft.confirm())
        }
        source = pins
        draft.refresh()
        XCTAssertTrue(draft.canCreate)
        source = nil
        XCTAssertFalse(draft.confirm())
        XCTAssertEqual(draft.issue, .systemRead)
        source = pins
        XCTAssertFalse(draft.confirm())
        draft.refresh()
        XCTAssertEqual(defaults.data(forKey: PinSetDefaults.key), old)
        XCTAssertTrue(draft.confirm())
        XCTAssertEqual(store.groups.count, 1)
        XCTAssertNil(store.selected)
        store.create()
        XCTAssertEqual(store.groups.count, 2)
        XCTAssertEqual(store.active?.name, "新工具集")
        XCTAssertEqual(store.active?.applications, [])
    }

    func testSourceReorderingNewPinAndReplacedOrMissingBinaryRequireFreshPreview() throws {
        let store = try fixture()
        let original = try XCTUnwrap(source)
        let old = try XCTUnwrap(defaults.data(forKey: PinSetDefaults.key))
        let another = systemTile(try apps.make("C", identifier: "test.c"))
        let draft = PinSetStore.SystemImport(store)
        func reject() {
            XCTAssertFalse(draft.confirm())
            XCTAssertEqual(draft.issue, .systemChanged)
            XCTAssertFalse(draft.canCreate)
            XCTAssertEqual(defaults.data(forKey: PinSetDefaults.key), old)
            draft.refresh()
        }
        source = original.reversed()
        reject()
        source = original + [another]
        reject()
        let a = try apps.make("A", identifier: "test.a")
        let binary = a.appendingPathComponent("Contents/MacOS/Sample")
        try FileManager.default.moveItem(at: binary, to: apps.root.appendingPathComponent("旧程序"))
        _ = try apps.make("A", identifier: "test.a")
        reject()
        try FileManager.default.moveItem(at: a, to: apps.root.appendingPathComponent("原件"))
        reject()
        XCTAssertTrue(draft.confirm())
        XCTAssertEqual(store.groups.first?.applications.map(\.application.identifier), ["test.b", "test.c"])
    }

    func testProtectionClosesTheConsentIntervalAndDisabledSetsDoNotReadTheSource() throws {
        let store = try fixture()
        store.setEnabled(false)
        XCTAssertNil(PinSetStore.SystemImport(store).preview)
        XCTAssertEqual(reads, 0)
        store.setEnabled(true)
        let privacy = PreviewPrivacy(defaults: defaults)
        let draft = PinSetStore.SystemImport(store)
        privacy.presentationProtected = true
        XCTAssertNil(PinSetStore.SystemImport(store).preview)
        privacy.presentationProtected = false
        draft.refresh()
        XCTAssertFalse(draft.confirm())
        XCTAssertEqual(reads, 1)
        XCTAssertTrue(store.groups.isEmpty)
    }

    func testWriteSyncAndReadbackFailuresOrForeignBytesNeverPublish() throws {
        let store = try fixture()
        store.create()
        let current = store.active
        let key = PinSetDefaults.key
        let before = try XCTUnwrap(defaults.data(forKey: key))
        let draft = PinSetStore.SystemImport(store)
        let subscription = store.changed.sink { _ in XCTFail("未核实写入不能发布") }
        defer { subscription.cancel() }
        for failure in [PinSetTestDefaults.Failure.write, .sync, .readback] {
            defaults.failure = failure
            XCTAssertFalse(draft.confirm())
            defaults.failure = nil
            XCTAssertEqual(draft.issue, .write)
            XCTAssertEqual(store.active, current)
            XCTAssertEqual(store.groups.count, 1)
            XCTAssertEqual(UserDefaults(suiteName: suite)?.data(forKey: key), before)
        }
        let foreign = Data("另一次写入".utf8)
        defaults.set(foreign, forKey: key)
        XCTAssertFalse(draft.confirm())
        XCTAssertEqual(draft.issue, .write)
        XCTAssertEqual(defaults.data(forKey: key), foreign)
        XCTAssertEqual(store.active, current)
    }
}
