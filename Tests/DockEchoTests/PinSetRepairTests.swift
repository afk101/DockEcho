import XCTest
@testable import DockEcho

final class PinSetTestDefaults: UserDefaults {
    enum Failure { case write, sync, readback }
    var failure: Failure?
    private var wrote = false

    override func set(_ value: Any?, forKey key: String) {
        if key == PinSetDefaults.key {
            if failure == .write { return }
            wrote = failure == .readback
        }
        super.set(value, forKey: key)
    }

    override func synchronize() -> Bool { failure != .sync && super.synchronize() }

    override func data(forKey key: String) -> Data? {
        if key == PinSetDefaults.key, failure == .readback, wrote { return nil }
        return super.data(forKey: key)
    }
}

@MainActor
final class PinSetRepairTests: XCTestCase {
    private let suite = UUID().uuidString
    private let apps = ToolApplications()
    private lazy var defaults = PinSetTestDefaults(suiteName: suite)!
    private var bytes: Data? { defaults.data(forKey: PinSetDefaults.key) }

    override func tearDown() {
        apps.clean()
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
    }

    private func fixture() throws -> (PinSetStore, PinSet, URL) {
        let store = PinSetStore(defaults: defaults)
        store.setEnabled(true)
        store.create()
        store.add(try apps.make("另一组/工具"), to: try XCTUnwrap(store.active?.id))
        store.create()
        let id = try XCTUnwrap(store.active?.id)
        let old = try apps.make("原件/工具")
        for url in [try apps.make("前", identifier: "test.first"), old, try apps.make("后", identifier: "test.last")] {
            store.add(url, to: id)
        }
        let group = try XCTUnwrap(store.active)
        store.toggleSeparator(before: group.applications[1], in: group)
        try FileManager.default.moveItem(at: old, to: apps.root.appendingPathComponent("移走"))
        let loaded = PinSetStore(defaults: defaults)
        XCTAssertEqual(loaded.missing, ["example.synthetic"])
        return (loaded, try XCTUnwrap(loaded.active), try apps.make("新安装/工具"))
    }

    func testOnlyConfirmedSlotChangesIncludingSamePathReinstall() throws {
        let (store, group, new) = try fixture()
        let other = try XCTUnwrap(store.groups.first)
        let portable = PortableSetting.snapshot(defaults)
        var expected = group
        for reinstall in [false, true] {
            if reinstall {
                try FileManager.default.moveItem(at: new, to: apps.root.appendingPathComponent("再次移走"))
                // 确认前的旧槽仍指向上次选中的安装。同一路径换了包也必须由用户重新选。
                _ = try apps.make("新安装/工具")
            }
            let current = reinstall ? PinSetStore(defaults: defaults) : store
            var writes = [Bool]()
            let observer = current.changed.sink { writes.append($0) }
            defer { observer.cancel() }
            let selected = try XCTUnwrap(current.active)
            let before = try XCTUnwrap(bytes)
            let candidate = try LaunchTarget(.application, url: new)
            XCTAssertNotEqual(selected.applications[1], candidate)
            for accept in [false, true] {
                let result = current.reselect(at: 1, in: selected, generation: current.repairGeneration, choose: {
                    XCTAssertEqual(self.bytes, before)
                    return new
                }, confirm: { choice in
                    XCTAssertEqual(choice, candidate)
                    XCTAssertEqual(current.active, selected)
                    XCTAssertEqual(self.bytes, before)
                    return accept
                })
                XCTAssertNil(result)
                if !accept { XCTAssertEqual(bytes, before); XCTAssertEqual(current.active, selected) }
            }
            expected.applications[1] = candidate
            XCTAssertEqual(current.groups, [other, expected])
            XCTAssertEqual(current.active, expected)
            XCTAssertTrue(current.missing.isEmpty)
            XCTAssertEqual(PinSetStore(defaults: defaults).groups, current.groups)
            XCTAssertEqual(writes, [true])
        }
        XCTAssertEqual(PortableSetting.snapshot(defaults), portable)
    }

    func testHealthySlotWrongIdentifierInvalidInstallationAndConflictingPathCannotBeConfirmed() throws {
        let (store, group, new) = try fixture()
        let before = try XCTUnwrap(bytes)
        func attempt(_ index: Int, _ url: URL?) -> PinSetIssue? {
            store.reselect(at: index, in: group, generation: store.repairGeneration, choose: {
                XCTAssertEqual(index, 1)
                return url
            }, confirm: { _ in XCTFail("不得确认"); return true })
        }
        XCTAssertEqual(attempt(0, new), .changed)
        XCTAssertNil(attempt(1, nil))
        XCTAssertEqual(attempt(1, apps.root), .application)
        XCTAssertEqual(attempt(1, try apps.make("同名/工具", identifier: "other")), .wrongIdentifier)
        XCTAssertEqual(attempt(1, try apps.make("后")), .duplicate)
        XCTAssertEqual(store.active, group)
        XCTAssertEqual(bytes, before)
    }

    func testPickerAndConfirmationRejectChangesEvenWhenReturningToOriginalSelection() throws {
        let (store, group, new) = try fixture()
        let old = store.repairGeneration
        XCTAssertEqual(store.reselect(at: 1, in: group, generation: old, choose: {
            store.select(nil)
            store.select(group.id)
            return new
        }, confirm: { _ in XCTFail(); return true }), .changed)
        XCTAssertEqual(store.reselect(at: 1, in: group, generation: old,
            choose: { XCTFail(); return nil }, confirm: { _ in XCTFail(); return true }), .changed)
        XCTAssertEqual(store.reselect(at: 1, in: group, generation: store.repairGeneration, choose: { new }) { _ in
            XCTAssertNil(store.reselect(at: 1, in: group, generation: store.repairGeneration,
                choose: { nil }, confirm: { _ in XCTFail(); return true }))
            return true
        }, .changed)
        XCTAssertEqual(store.active, group)
        XCTAssertEqual(store.reselect(at: 1, in: group, generation: store.repairGeneration, choose: { new }) { _ in
            store.move(group.applications[1], in: group.id, up: true)
            return true
        }, .changed)
        var moved = group
        moved.applications.swapAt(0, 1)
        XCTAssertEqual(PinSetStore(defaults: defaults).active, moved)
    }

    func testRestoredOriginalAndReplacedCandidateInvalidateConfirmation() throws {
        let (store, group, new) = try fixture()
        let before = try XCTUnwrap(bytes)
        let binary = new.appendingPathComponent("Contents/MacOS/Sample")
        for (source, destination) in [(binary, apps.root.appendingPathComponent("旧程序")),
                                      (apps.root.appendingPathComponent("移走"), group.applications[1].url)] {
            XCTAssertEqual(store.reselect(at: 1, in: group, generation: store.repairGeneration, choose: { new }) { _ in
                do {
                    try FileManager.default.moveItem(at: source, to: destination)
                    if source == binary { _ = try self.apps.make("新安装/工具") }
                } catch { XCTFail(error.localizedDescription) }
                return true
            }, .changed)
            XCTAssertEqual(bytes, before)
            XCTAssertEqual(store.active, group)
        }
        XCTAssertTrue(group.applications[1].isInstalledApp)
    }

    func testProtectionInvalidatesBothModalStepsEvenAfterTurningItOff() throws {
        let (store, group, new) = try fixture()
        let before = try XCTUnwrap(bytes)
        let privacy = PreviewPrivacy(defaults: defaults)
        for inPicker in [true, false] {
            func protect() { privacy.presentationProtected = true; privacy.presentationProtected = false }
            XCTAssertEqual(store.reselect(at: 1, in: group, generation: store.repairGeneration, choose: {
                if inPicker { protect() }
                return new
            }, confirm: { _ in
                XCTAssertFalse(inPicker)
                protect()
                return true
            }), .changed)
            XCTAssertEqual(bytes, before)
            XCTAssertEqual(store.active, group)
        }
    }

    func testRejectedWriteReadbackFailureAndForeignBytesNeverPublishRepair() throws {
        let (store, group, new) = try fixture()
        let before = try XCTUnwrap(bytes)
        let observer = store.changed.sink { _ in XCTFail("不应更新副本") }
        defer { observer.cancel() }
        for failure in [PinSetTestDefaults.Failure.write, .sync, .readback] {
            defaults.failure = failure
            let result = store.reselect(at: 1, in: group, generation: store.repairGeneration,
                                        choose: { new }, confirm: { _ in true })
            defaults.failure = nil
            XCTAssertEqual(result, .write)
            XCTAssertEqual(store.active, group)
            XCTAssertEqual(bytes, before)
        }
        let foreign = Data("外部修改".utf8)
        XCTAssertEqual(store.reselect(at: 1, in: group, generation: store.repairGeneration, choose: { new }) { _ in
            self.defaults.set(foreign, forKey: PinSetDefaults.key)
            return true
        }, .changed)
        XCTAssertEqual(bytes, foreign)
        XCTAssertEqual(store.active, group)
    }
}
