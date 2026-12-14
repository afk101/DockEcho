import AppKit
import Combine
import XCTest
@testable import DockEcho

@MainActor
final class FocusedWindowMoveShortcutTests: XCTestCase {
    private let action = ShortcutAction.moveFocusedWindow

    func testDirectionalCommandsAreIndependentPausedAndLocalOnly() throws {
        let f = ShortcutFixture()
        let keys = f.makeManager(defaults: f.defaults)
        keys.start()
        defer { keys.stop(); f.cleanUp() }
        let baseline = try JSONEncoder().encode(SettingsArchive(defaults: f.defaults))
        XCTAssertEqual(f.registrar.attempts, 0)
        for (index, direction) in WindowMoveDirection.allCases.enumerated() {
            let action = direction.action
            let key = try XCTUnwrap(ShortcutKey(code: UInt16(index), flags: [.control, .shift]))
            keys.beginRecording(action)
            keys.finishRecording(key)
            let forged = Data(#"["DockEcho",1,[["\#(action.rawValue)",2,2304,true]]]"#.utf8)
            XCTAssertThrowsError(try JSONDecoder().decode(SettingsArchive.self, from: forged)) {
                XCTAssertEqual($0 as? TransferError, .field)
            }
        }
        let saved = keys.choices
        XCTAssertEqual(saved.count, 4)
        XCTAssertNil(saved[action])
        keys.beginRecording(.moveWindowRight)
        keys.finishRecording(saved[.moveWindowLeft]?.key)
        XCTAssertTrue(keys.feedback[.moveWindowRight]?.contains("占用") == true)
        XCTAssertEqual(keys.choices, saved)
        keys.stop()
        keys.start()
        XCTAssertEqual(keys.choices, saved)
        for setting in [PreviewPrivacyKeys.presentation, PreviewPrivacyKeys.paused] {
            keys.beginRecording(.moveWindowUp)
            f.defaults.set(true, forKey: setting)
            keys.refreshAvailability()
            XCTAssertNil(keys.recording)
            XCTAssertTrue(f.registrar.callbacks.isEmpty)
            f.defaults.set(false, forKey: setting)
            keys.refreshAvailability()
            XCTAssertEqual(keys.choices, saved)
            XCTAssertEqual(f.registrar.callbacks.count, 4)
        }
        XCTAssertEqual(try JSONEncoder().encode(SettingsArchive(defaults: f.defaults)), baseline)
    }

    func testOptInConflictRollbackRelaunchAndNoV1ImportOrExport() throws {
        let f = ShortcutFixture()
        let keys = f.makeManager()
        keys.start()
        defer { keys.stop(); f.cleanUp() }
        XCTAssertTrue(keys.canRecord(action))
        XCTAssertTrue(keys.choices.isEmpty)
        XCTAssertEqual(f.registrar.attempts, 0)
        keys.beginRecording(.toggleCopies)
        keys.finishRecording(f.first)
        keys.beginRecording(action)
        keys.finishRecording(f.second)
        let saved = try XCTUnwrap(f.defaults.data(forKey: action.rawValue))
        keys.beginRecording(action)
        try XCTUnwrap(f.registrar.callbacks[f.first])()
        XCTAssertTrue(keys.feedback[action]?.contains("仍使用原快捷键") == true)
        XCTAssertEqual(f.defaults.data(forKey: action.rawValue), saved)
        XCTAssertEqual(Set(f.registrar.callbacks.keys), [f.first, f.second])
        XCTAssertFalse(SettingsArchive(defaults: f.defaults).items.map(\.id).contains(action.rawValue))
        let archive = Data(#"["DockEcho",1,[["shortcutMoveFocusedWindow",2,2304,true]]]"#.utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(SettingsArchive.self, from: archive)) {
            XCTAssertEqual($0 as? TransferError, .field)
        }
        keys.stop()
        keys.start()
        XCTAssertEqual(keys.choices[action]?.key, f.second)
        XCTAssertNotNil(f.registrar.callbacks[f.second])
        keys.setEnabled(false, for: action)
        XCTAssertNil(f.registrar.callbacks[f.second])
        keys.setEnabled(true, for: action)
        XCTAssertNotNil(f.registrar.callbacks[f.second])
        keys.delete(action)
        XCTAssertNil(f.defaults.object(forKey: action.rawValue))
        XCTAssertEqual(Set(f.registrar.callbacks.keys), [f.first])
    }

    func testPressOnlySamplesPointerInPointerModeAndStaleTokensCannotMove() throws {
        let f = ShortcutFixture()
        var samples = 0
        let keys = DockEchoShortcuts(defaults: f.defaults, registrar: f.registrar, notifications: f.center) {
            samples += 1
            return f.display
        }
        keys.start()
        defer { keys.stop(); f.cleanUp() }
        var notices = [Notification]()
        let observer = f.center.publisher(for: .dockEchoMoveFocusedWindowRequested).sink { notices.append($0) }
        defer { observer.cancel() }
        keys.beginRecording(action)
        keys.finishRecording(f.first)
        let press = try XCTUnwrap(f.registrar.callbacks[f.first])
        press()
        XCTAssertEqual(samples, 0)
        XCTAssertNil(notices.first?.userInfo)
        let registration = try XCTUnwrap(notices.first?.object as? UUID)
        XCTAssertTrue(keys.isCurrent(registration, for: action))
        f.defaults.set(FocusedWindowTarget.pointer.rawValue, forKey: FocusedWindowMoveDefaults.target)
        press()
        f.display = 35
        press()
        XCTAssertEqual(samples, 2)
        XCTAssertEqual(notices.compactMap { $0.userInfo?[ShortcutConstants.displayIDKey] as? CGDirectDisplayID }, [12, 35])
        keys.beginRecording(.toggleCopies)
        XCTAssertFalse(keys.isCurrent(registration, for: action))
        press()
        XCTAssertNil(keys.choices[.toggleCopies])
        keys.beginRecording(action)
        keys.finishRecording(f.second)
        XCTAssertFalse(keys.isCurrent(registration, for: action))
        press()
        XCTAssertEqual(notices.count, 3)
    }

    func testProtectionCancelsRecordingReleasesAndDoesNotReplay() throws {
        let f = ShortcutFixture()
        let keys = f.makeManager()
        keys.start()
        defer { keys.stop(); f.cleanUp() }
        var requests = 0
        let observer = f.center.publisher(for: .dockEchoMoveFocusedWindowRequested).sink { _ in requests += 1 }
        defer { observer.cancel() }
        keys.beginRecording(action)
        keys.finishRecording(f.first)
        for key in [PreviewPrivacyKeys.paused, PreviewPrivacyKeys.presentation] {
            let stale = try XCTUnwrap(f.registrar.callbacks[f.first])
            keys.beginRecording(action)
            f.defaults.set(true, forKey: key)
            stale()
            XCTAssertNil(keys.recording)
            XCTAssertFalse(keys.canRecord(action))
            XCTAssertTrue(f.registrar.callbacks.isEmpty)
            XCTAssertEqual(keys.choices[action]?.key, f.first)
            f.defaults.set(false, forKey: key)
            keys.refreshAvailability()
            stale()
            XCTAssertEqual(requests, 0)
        }
        try XCTUnwrap(f.registrar.callbacks[f.first])()
        XCTAssertEqual(requests, 1)
        f.defaults.set(true, forKey: PreviewPrivacyKeys.presentation)
        keys.refreshAvailability()
        f.registrar.rejected[f.first] = .conflict
        f.defaults.set(false, forKey: PreviewPrivacyKeys.presentation)
        keys.refreshAvailability()
        XCTAssertNil(f.registrar.callbacks[f.first])
        XCTAssertEqual(keys.choices[action]?.key, f.first)
        XCTAssertTrue(keys.feedback[action]?.contains("未生效") == true)
    }
}
