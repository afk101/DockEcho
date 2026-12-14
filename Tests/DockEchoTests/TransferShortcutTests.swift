import XCTest
@testable import DockEcho

final class ReadOnlyShortcutDefaults: UserDefaults {
    var blocked = false
    override func set(_ value: Any?, forKey key: String) {
        if !blocked { super.set(value, forKey: key) }
    }

    override func removeObject(forKey key: String) {
        if !blocked { super.removeObject(forKey: key) }
    }
}

@MainActor
final class TransferShortcutTests: XCTestCase {
    func testRegistrationFailureRevokedConfirmationAndWriteFailureKeepOldToken() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let domain = try XCTUnwrap(ReadOnlyShortcutDefaults(suiteName: f.suite))
        let manager = f.makeManager(defaults: domain)
        manager.start()
        defer { manager.stop() }
        manager.beginRecording(.toggleCopies)
        manager.finishRecording(f.first)
        let previous = domain.data(forKey: ShortcutAction.toggleCopies.rawValue)
        let next = ShortcutPreference(key: f.second, enabled: true)
        var live = true
        func attempt(_ expected: TransferResult) {
            XCTAssertEqual(manager.importChoice(next, for: .toggleCopies) { live }, expected)
            XCTAssertEqual(domain.data(forKey: ShortcutAction.toggleCopies.rawValue), previous)
            XCTAssertEqual(manager.choices[.toggleCopies]?.key, f.first)
            XCTAssertNotNil(f.registrar.callbacks[f.first])
            XCTAssertNil(f.registrar.callbacks[f.second])
        }
        f.registrar.rejected[f.second] = .conflict
        attempt(.conflict)
        f.registrar.rejected[f.second] = .unavailable
        attempt(.unavailable)
        f.registrar.rejected[f.second] = nil
        f.registrar.onRegistration = { live = false }
        attempt(.stale)
        f.registrar.onRegistration = nil
        live = true
        domain.blocked = true
        attempt(.failed)
        domain.blocked = false
        XCTAssertEqual(manager.importChoice(next, for: .toggleCopies) { true }, .applied)
        XCTAssertNil(f.registrar.callbacks[f.first])
        XCTAssertNotNil(f.registrar.callbacks[f.second])
        manager.stop()
        manager.start()
        XCTAssertEqual(manager.choices[.toggleCopies], next)
        XCTAssertNotNil(f.registrar.callbacks[f.second])
    }

    func testDisabledChoiceDoesNotRegisterAndImportWillNotStartFeatures() {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let manager = f.makeManager()
        manager.start()
        defer { manager.stop() }
        let disabled = ShortcutPreference(key: f.first, enabled: false)
        let enabled = ShortcutPreference(key: f.first, enabled: true)
        XCTAssertEqual(manager.importChoice(disabled, for: .toggleCopies) { true }, .applied)
        XCTAssertEqual(manager.importChoice(enabled, for: .openFileTray) { true }, .inactive)
        XCTAssertEqual(manager.importChoice(enabled, for: .openWindowSearch) { true }, .inactive)
        XCTAssertFalse(f.defaults.fileTrayAvailable || f.defaults.windowSearchEnabled)
        XCTAssertEqual(f.registrar.attempts, 0)
        f.defaults.set(true, forKey: WindowSearchDefaults.enabled)
        manager.refreshAvailability()
        XCTAssertEqual(manager.importChoice(enabled, for: .openWindowSearch) { true }, .conflict)
        XCTAssertEqual(f.registrar.attempts, 0)
        manager.stop()
        manager.start()
        XCTAssertEqual(manager.choices, [.toggleCopies: disabled])
        XCTAssertTrue(f.registrar.callbacks.isEmpty)
    }
}
