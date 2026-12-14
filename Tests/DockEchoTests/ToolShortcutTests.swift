import AppKit
import Combine
import XCTest
@testable import DockEcho

@MainActor
final class ToolShortcutTests: XCTestCase {
    func testLocalOnlyOptInConflictAndRestart() throws {
        let f = ShortcutFixture()
        let keys = f.makeManager()
        keys.start()
        defer { keys.stop(); f.cleanUp() }
        let action = try XCTUnwrap(ShortcutAction(rawValue: "shortcutOpenTools"))
        XCTAssertFalse(keys.canRecord(action))
        f.defaults.set(true, forKey: ToolPreferences.enabledKey)
        keys.refreshAvailability()
        XCTAssertTrue(keys.canRecord(action))
        XCTAssertNil(keys.choices[action])
        XCTAssertEqual(f.registrar.attempts, 0)

        keys.beginRecording(.moveFocusedWindow)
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
        let archive = Data(#"["DockEcho",1,[["shortcutOpenTools",2,2304,true]]]"#.utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(SettingsArchive.self, from: archive)) {
            XCTAssertEqual($0 as? TransferError, .field)
        }

        keys.stop()
        let reopened = f.makeManager()
        reopened.start()
        defer { reopened.stop() }
        XCTAssertEqual(reopened.choices[action]?.key, f.second)
        XCTAssertNotNil(f.registrar.callbacks[f.second])
        reopened.setEnabled(false, for: action)
        reopened.stop()
        reopened.start()
        XCTAssertNil(f.registrar.callbacks[f.second])
        XCTAssertFalse(try XCTUnwrap(reopened.choices[action]).enabled)
        reopened.delete(action)
        XCTAssertNil(f.defaults.object(forKey: action.rawValue))
        XCTAssertEqual(Set(f.registrar.callbacks.keys), [f.first])
    }

    func testOnlyCurrentRegistrationPostsOnePointerSampleAndNeverReplays() throws {
        let f = ShortcutFixture()
        f.defaults.set(true, forKey: ToolPreferences.enabledKey)
        var samples = 0
        let keys = DockEchoShortcuts(defaults: f.defaults, registrar: f.registrar, notifications: f.center) {
            samples += 1
            return f.display
        }
        keys.start()
        var displays = [CGDirectDisplayID]()
        let observer = f.center.publisher(for: .dockEchoOpenToolsRequested).sink {
            if let id = $0.userInfo?[ShortcutConstants.displayIDKey] as? CGDirectDisplayID { displays.append(id) }
        }
        defer { observer.cancel(); keys.stop(); f.cleanUp() }
        keys.beginRecording(.openTools)
        keys.finishRecording(f.first)
        let open = try XCTUnwrap(f.registrar.callbacks[f.first])
        for id in [12, nil, 0, 31] as [CGDirectDisplayID?] {
            f.display = id
            open()
        }
        XCTAssertEqual(displays, [12, 31])
        XCTAssertEqual(samples, 4)

        for (key, blocked) in [(ToolPreferences.enabledKey, false), (PreviewPrivacyKeys.presentation, true)] {
            let retired = try XCTUnwrap(f.registrar.callbacks[f.first])
            keys.beginRecording(.openTools)
            f.defaults.set(blocked, forKey: key)
            retired()
            XCTAssertNil(keys.recording)
            XCTAssertFalse(keys.canRecord(.openTools))
            XCTAssertTrue(f.registrar.callbacks.isEmpty)
            XCTAssertEqual(keys.choices[.openTools]?.key, f.first)
            f.defaults.set(!blocked, forKey: key)
            keys.refreshAvailability()
            retired()
            XCTAssertEqual(samples, 4)
        }
        try XCTUnwrap(f.registrar.callbacks[f.first])()
        XCTAssertEqual(displays, [12, 31, 31])
        f.defaults.set(true, forKey: PreviewPrivacyKeys.presentation)
        keys.refreshAvailability()
        f.registrar.rejected[f.first] = .conflict
        f.defaults.set(false, forKey: PreviewPrivacyKeys.presentation)
        keys.refreshAvailability()
        XCTAssertNil(f.registrar.callbacks[f.first])
        XCTAssertTrue(keys.feedback[.openTools]?.contains("未生效") == true)
        XCTAssertEqual(keys.choices[.openTools]?.key, f.first)
    }
}
