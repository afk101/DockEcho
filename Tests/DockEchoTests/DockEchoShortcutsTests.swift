import AppKit
import Carbon.HIToolbox
import Combine
import XCTest
@testable import DockEcho

@MainActor
final class TestShortcutRegistrar: ShortcutRegistrar {
    var callbacks: [ShortcutKey: () -> Void] = [:]
    var rejected: [ShortcutKey: ShortcutRegistrationError] = [:]
    var attempts = 0
    var onRelease: (() -> Void)?
    var onRegistration: (() -> Void)?

    func register(_ key: ShortcutKey, onPress: @escaping () -> Void) throws -> AnyCancellable {
        attempts += 1
        if let reason = rejected[key] { throw reason }
        guard callbacks[key] == nil else { throw ShortcutRegistrationError.conflict }
        callbacks[key] = onPress
        onRegistration?()
        return AnyCancellable { [weak self] in
            self?.callbacks[key] = nil
            self?.onRelease?()
        }
    }
}

@MainActor
final class ShortcutFixture {
    let suite = "DockEcho.Shortcuts." + UUID().uuidString
    lazy var defaults = UserDefaults(suiteName: suite)!
    let registrar = TestShortcutRegistrar()
    let center = NotificationCenter()
    var display: CGDirectDisplayID? = 12
    let first = ShortcutKey(code: UInt16(kVK_ANSI_D), flags: [.option, .command])!
    let second = ShortcutKey(code: UInt16(kVK_ANSI_T), flags: [.control, .shift])!

    func makeManager() -> DockEchoShortcuts {
        DockEchoShortcuts(defaults: UserDefaults(suiteName: suite)!, registrar: registrar, notifications: center) {
            [weak self] in self?.display
        }
    }

    func cleanUp() {
        defaults.removePersistentDomain(forName: suite)
    }
}

final class DockEchoShortcutsTests: XCTestCase {
    @MainActor func testEmptyDefaultsRebindingReopenDisableRestoreAndDelete() {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let manager = f.makeManager()
        manager.start()
        XCTAssertTrue(manager.choices.isEmpty)
        XCTAssertEqual(f.registrar.attempts, 0)
        XCTAssertFalse(manager.canRecord(.openFileTray))
        manager.beginRecording(.toggleCopies)
        manager.finishRecording(f.first)
        manager.beginRecording(.toggleCopies)
        manager.finishRecording(f.second)
        XCTAssertNil(f.registrar.callbacks[f.first])
        XCTAssertNotNil(f.registrar.callbacks[f.second])
        manager.start()
        XCTAssertEqual(f.registrar.attempts, 2)
        manager.stop()
        XCTAssertTrue(f.registrar.callbacks.isEmpty)

        let reopened = f.makeManager()
        reopened.start()
        XCTAssertEqual(reopened.choices[.toggleCopies]?.key, f.second)
        XCTAssertNotNil(f.registrar.callbacks[f.second])
        reopened.setEnabled(false, for: .toggleCopies)
        XCTAssertTrue(f.registrar.callbacks.isEmpty)
        reopened.stop()
        let disabled = f.makeManager()
        disabled.start()
        XCTAssertFalse(disabled.choices[.toggleCopies]!.enabled)
        XCTAssertTrue(f.registrar.callbacks.isEmpty)
        disabled.setEnabled(true, for: .toggleCopies)
        XCTAssertNotNil(f.registrar.callbacks[f.second])
        disabled.delete(.toggleCopies)
        XCTAssertTrue(f.registrar.callbacks.isEmpty)
        disabled.stop()
        disabled.start()
        XCTAssertTrue(disabled.choices.isEmpty)
        XCTAssertNil(f.defaults.object(forKey: ShortcutAction.toggleCopies.rawValue))
        disabled.stop()
    }

    @MainActor func testInvalidConflictAndServiceFailureKeepOldRegistrationAndStorage() {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let manager = f.makeManager()
        manager.start()
        manager.beginRecording(.toggleCopies)
        manager.finishRecording(f.first)
        let saved = f.defaults.data(forKey: ShortcutAction.toggleCopies.rawValue)
        XCTAssertNotNil(saved)
        for reason in [ShortcutRegistrationError.conflict, .unavailable] {
            f.registrar.rejected[f.second] = reason
            manager.beginRecording(.toggleCopies)
            manager.finishRecording(f.second)
            XCTAssertTrue(manager.feedback[.toggleCopies]?.contains("仍使用原快捷键") == true)
            XCTAssertNotNil(f.registrar.callbacks[f.first])
            XCTAssertNil(f.registrar.callbacks[f.second])
            XCTAssertEqual(f.defaults.data(forKey: ShortcutAction.toggleCopies.rawValue), saved)
        }
        manager.beginRecording(.toggleCopies)
        manager.finishRecording(nil)
        XCTAssertEqual(manager.choices[.toggleCopies]?.key, f.first)
        manager.stop()
        f.registrar.rejected[f.first] = .conflict
        manager.start()
        XCTAssertTrue(manager.feedback[.toggleCopies]?.contains("未生效") == true)
        XCTAssertTrue(f.registrar.callbacks.isEmpty)
        XCTAssertEqual(f.defaults.data(forKey: ShortcutAction.toggleCopies.rawValue), saved)
        manager.stop()
    }

    @MainActor func testOwnedChordDuringRecordingReportsConflictInsteadOfExecuting() {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        f.defaults.set(true, forKey: "fileTrayEnabled")
        let manager = f.makeManager()
        manager.start()
        manager.beginRecording(.toggleCopies)
        manager.finishRecording(f.first)
        manager.beginRecording(.openFileTray)
        manager.finishRecording(f.second)
        var received = 0
        let observer = f.center.publisher(for: .dockEchoToggleCopiesRequested).sink { _ in received += 1 }
        defer { observer.cancel() }
        manager.beginRecording(.openFileTray)
        f.registrar.callbacks[f.first]?()
        XCTAssertNil(manager.recording)
        XCTAssertEqual(received, 0)
        XCTAssertEqual(manager.choices[.openFileTray]?.key, f.second)
        XCTAssertTrue(manager.feedback[.openFileTray]?.contains("占用") == true)
        XCTAssertEqual(f.registrar.attempts, 2)
        manager.stop()
    }

    @MainActor func testIndependentNotificationsResolvePointerAtTriggerAndIgnoreRetiredCallbacks() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        f.defaults.set(true, forKey: "fileTrayEnabled")
        let manager = f.makeManager()
        manager.start()
        var copies = 0
        var displays: [CGDirectDisplayID] = []
        let copyObserver = f.center.publisher(for: .dockEchoToggleCopiesRequested).sink { _ in copies += 1 }
        let trayObserver = f.center.publisher(for: .dockEchoOpenFileTrayRequested).sink { notice in
            if let id = notice.userInfo?["displayID"] as? CGDirectDisplayID { displays.append(id) }
        }
        defer { copyObserver.cancel(); trayObserver.cancel() }
        manager.beginRecording(.toggleCopies)
        manager.finishRecording(f.first)
        manager.beginRecording(.openFileTray)
        manager.finishRecording(f.second)
        let toggle = try XCTUnwrap(f.registrar.callbacks[f.first])
        let openTray = try XCTUnwrap(f.registrar.callbacks[f.second])
        toggle()
        XCTAssertEqual(copies, 1)
        XCTAssertTrue(displays.isEmpty)
        openTray()
        f.display = 27
        openTray()
        f.display = nil
        openTray()
        f.display = 0
        openTray()
        manager.stop()
        f.display = 18
        openTray()
        toggle()
        XCTAssertEqual(copies, 1)
        XCTAssertEqual(displays, [12, 27])
    }

    @MainActor func testTrayFollowsLiveDefaultsWithoutLosingChoiceOrReenablingDisabledKey() async {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        f.defaults.set(true, forKey: "fileTrayEnabled")
        let manager = DockEchoShortcuts(defaults: f.defaults, registrar: f.registrar, notifications: f.center) { 1 }
        manager.start()
        manager.beginRecording(.toggleCopies)
        manager.finishRecording(f.first)
        manager.beginRecording(.openFileTray)
        manager.finishRecording(f.second)
        manager.beginRecording(.openFileTray)
        let released = expectation(description: "Release just the tray registration")
        f.registrar.onRelease = { released.fulfill() }
        f.defaults.set(false, forKey: "fileTrayEnabled")
        await fulfillment(of: [released], timeout: 2)
        f.registrar.onRelease = nil
        XCTAssertNil(manager.recording)
        XCTAssertFalse(manager.canRecord(.openFileTray))
        XCTAssertNil(f.registrar.callbacks[f.second])
        XCTAssertNotNil(f.registrar.callbacks[f.first])
        XCTAssertEqual(manager.choices[.openFileTray]?.key, f.second)

        let restored = expectation(description: "Reclaim the saved tray registration")
        f.registrar.onRegistration = { restored.fulfill() }
        f.defaults.set(true, forKey: "fileTrayEnabled")
        await fulfillment(of: [restored], timeout: 2)
        f.registrar.onRegistration = nil
        XCTAssertNotNil(f.registrar.callbacks[f.second])
        manager.setEnabled(false, for: .openFileTray)
        f.defaults.set(false, forKey: "fileTrayEnabled")
        manager.refreshFileTray()
        f.defaults.set(true, forKey: "fileTrayEnabled")
        manager.refreshFileTray()
        XCTAssertNil(f.registrar.callbacks[f.second])
        manager.stop()
    }

    @MainActor func testClosedTrayAtStartupAndConflictOnResumeKeepTheSavedKey() {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        f.defaults.set(true, forKey: "fileTrayEnabled")
        let manager = f.makeManager()
        manager.start()
        manager.beginRecording(.openFileTray)
        manager.finishRecording(f.first)
        manager.stop()
        f.defaults.set(false, forKey: "fileTrayEnabled")
        let reopened = f.makeManager()
        reopened.start()
        XCTAssertTrue(f.registrar.callbacks.isEmpty)
        XCTAssertEqual(reopened.choices[.openFileTray]?.key, f.first)
        f.registrar.rejected[f.first] = .conflict
        f.defaults.set(true, forKey: "fileTrayEnabled")
        reopened.refreshFileTray()
        XCTAssertTrue(f.registrar.callbacks.isEmpty)
        XCTAssertTrue(reopened.feedback[.openFileTray]?.contains("占用") == true)
        f.registrar.rejected[f.first] = nil
        reopened.setEnabled(true, for: .openFileTray)
        XCTAssertNotNil(f.registrar.callbacks[f.first])
        XCTAssertNil(reopened.feedback[.openFileTray])
        reopened.stop()
    }

    @MainActor func testMalformedPreferencesCannotCauseARegistration() {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        f.defaults.set(true, forKey: "fileTrayEnabled")
        f.defaults.set(Data("invalid".utf8), forKey: ShortcutAction.toggleCopies.rawValue)
        let invalid = #"{"key":{"code":8,"modifiers":256},"enabled":true}"#
        f.defaults.set(Data(invalid.utf8), forKey: ShortcutAction.openFileTray.rawValue)
        let manager = f.makeManager()
        manager.start()
        XCTAssertTrue(manager.choices.isEmpty)
        XCTAssertEqual(f.registrar.attempts, 0)
        manager.stop()
    }
}
