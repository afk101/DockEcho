import AppKit
import Combine
import XCTest
@testable import DockEcho

@MainActor
final class AdjacentFocusShortcutTests: XCTestCase {
    func testFourKeysAreOptInConflictSafeLocalAndRetireOldRegistrations() throws {
        let f = ShortcutFixture()
        let keys = f.makeManager(defaults: f.defaults)
        keys.start()
        defer { keys.stop(); f.cleanUp() }
        XCTAssertEqual(f.registrar.attempts, 0)
        let original = SettingsArchive(defaults: f.defaults).items
        keys.beginRecording(.moveWindowRight)
        keys.finishRecording(f.first)
        var calls = 0
        let token = f.center.publisher(for: .dockEchoAdjacentFocusRequested).sink { _ in calls += 1 }
        defer { token.cancel() }
        for (index, direction) in WindowMoveDirection.allCases.enumerated() {
            let action = direction.focusAction
            XCTAssertNil(keys.choices[action])
            let key = try XCTUnwrap(ShortcutKey(code: UInt16(index), flags: [.control, .shift]))
            keys.beginRecording(action)
            keys.finishRecording(key)
            XCTAssertEqual(keys.choices[action]?.key, key)
            let archive = Data(#"["DockEcho",1,[["\#(action.rawValue)",2,2304,true]]]"#.utf8)
            XCTAssertThrowsError(try JSONDecoder().decode(SettingsArchive.self, from: archive)) {
                XCTAssertEqual($0 as? TransferError, .field)
            }
        }
        let all = keys.choices
        XCTAssertEqual(all.count, 5)
        XCTAssertEqual(SettingsArchive(defaults: f.defaults).items, original)
        let right = try XCTUnwrap(all[.focusRight]?.key)
        let old = try XCTUnwrap(f.registrar.callbacks[right])
        keys.beginRecording(.focusRight)
        try XCTUnwrap(f.registrar.callbacks[f.first])()
        XCTAssertEqual(keys.choices, all)
        XCTAssertTrue(keys.feedback[.focusRight]?.contains("仍使用原快捷键") == true)
        old()
        keys.setEnabled(false, for: .focusRight)
        old()
        XCTAssertEqual(calls, 1)
        keys.stop()
        keys.start()
        XCTAssertEqual(keys.choices[.focusRight], ShortcutPreference(key: right, enabled: false))
        XCTAssertNil(f.registrar.callbacks[right])
        keys.setEnabled(true, for: .focusRight)
        for key in [PreviewPrivacyKeys.paused, PreviewPrivacyKeys.presentation] {
            let press = try XCTUnwrap(f.registrar.callbacks[right])
            f.defaults.set(true, forKey: key)
            press()
            XCTAssertTrue(f.registrar.callbacks.isEmpty)
            f.defaults.set(false, forKey: key)
            keys.refreshAvailability()
            press()
            XCTAssertEqual(calls, 1)
            XCTAssertEqual(keys.choices, all)
        }
        let last = try XCTUnwrap(f.registrar.callbacks[right])
        last()
        keys.delete(.focusRight)
        last()
        XCTAssertEqual(calls, 2)
        XCTAssertNil(f.defaults.object(forKey: ShortcutAction.focusRight.rawValue))
        XCTAssertEqual(keys.choices[.moveWindowRight]?.key, f.first)
    }

    func testOriginalTokenRoutesAllFourDirectionsWithoutReadingPointerOrPostingMove() throws {
        _ = NSApplication.shared
        let s = AdjacentFocusScene()
        let f = s.f
        let keys = DockEchoShortcuts(defaults: f.defaults, registrar: f.registrar, notifications: f.center) {
            XCTFail("The pointer is on the left and must not be consulted")
            return s.screens[0].id
        }
        f.defaults.set("pointer", forKey: FocusedWindowMoveDefaults.target)
        let settings = DockEchoSettings.isolated(f.defaults, shortcuts: keys, privacy: s.privacy)
        let app = AppDelegate(settings: settings, notifications: f.center, permissionState: { (false, false) })
        _ = app.startCommands()
        let token = f.center.publisher(for: .dockEchoMoveFocusedWindowRequested).sink { _ in XCTFail("Move") }
        defer {
            token.cancel()
            app.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
            f.cleanUp()
        }
        let c = app.adjacentFocus
        s.screens += [AdjacentFocusScene.makeDisplay(3, x: 760, y: -800), AdjacentFocusScene.makeDisplay(4, x: 760, y: 800)]
        s.owners = Array(repeating: 0, count: s.elements.count)
        s.frames[2] = s.frames[0].offsetBy(dx: 0, dy: 800)
        s.frames[5] = s.frames[0].offsetBy(dx: 0, dy: -800)
        s.normal.insert(5)
        let original = s.frames
        c.displays = { s.screens }
        c.independent = { _ in true }
        c.catalog = s.catalog()
        c.frontmost = { s.apps[0] }
        c.systemFocus = { s.index($0.element) == s.active }
        c.hasAccess = { true }
        c.idle = { true }
        var prepared = [Int]()
        c.prepare = { s.active = s.index($0); prepared.append(s.active); return true }
        c.activate = { _ in XCTFail("Same app"); return false }
        c.present = { _ in XCTFail("Single window") }
        f.center.post(name: .dockEchoAdjacentFocusRequested, object: UUID())
        XCTAssertFalse(c.busy)
        for (i, direction) in WindowMoveDirection.allCases.enumerated() {
            s.active = 0
            let key = try XCTUnwrap(ShortcutKey(code: UInt16(i), flags: [.control, .option]))
            keys.beginRecording(direction.focusAction)
            keys.finishRecording(key)
            let press = try XCTUnwrap(f.registrar.callbacks[key])
            press()
            let end = Date().addingTimeInterval(2)
            while c.busy && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
            XCTAssertFalse(c.busy)
            XCTAssertEqual(s.active, [3, 1, 2, 5][i])
            keys.delete(direction.focusAction)
            press()
            XCTAssertFalse(c.busy)
        }
        XCTAssertEqual(prepared, [3, 1, 2, 5])
        XCTAssertEqual(s.frames, original)
        XCTAssertTrue(s.reads.isEmpty)
        XCTAssertNil(MoveUndo.current?.notice)
    }
}
