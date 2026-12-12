import AppKit
import Combine
import XCTest
@testable import DockEcho

@MainActor
final class WindowSearchShortcutTests: XCTestCase {
    func testOptInAndConflictKeepExistingKeysIntact() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let manager = DockEchoShortcuts(defaults: f.defaults, registrar: f.registrar, notifications: f.center) { f.display }
        manager.start()
        defer { manager.stop() }
        let search = try XCTUnwrap(ShortcutAction(rawValue: "shortcutOpenWindowSearch"))
        XCTAssertFalse(manager.canRecord(search))
        manager.beginRecording(.toggleCopies)
        manager.finishRecording(f.first)
        let previous = f.defaults.data(forKey: ShortcutAction.toggleCopies.rawValue)
        f.defaults.set(true, forKey: "windowSearchEnabled")
        manager.refreshAvailability()
        XCTAssertTrue(manager.canRecord(search))
        XCTAssertEqual(f.registrar.attempts, 1)
        manager.beginRecording(search)
        manager.finishRecording(f.second)
        let saved = try XCTUnwrap(f.defaults.data(forKey: search.rawValue))
        manager.beginRecording(search)
        f.registrar.callbacks[f.first]?()
        XCTAssertTrue(manager.feedback[search]?.contains("占用") == true)
        XCTAssertEqual(f.defaults.data(forKey: search.rawValue), saved)
        XCTAssertEqual(f.defaults.data(forKey: ShortcutAction.toggleCopies.rawValue), previous)

        let callback = try XCTUnwrap(f.registrar.callbacks[f.second])
        var count = 0
        let observer = f.center.publisher(for: .dockEchoOpenWindowSearchRequested).sink { note in
            XCTAssertEqual(note.userInfo?[ShortcutConstants.displayIDKey] as? CGDirectDisplayID, 12)
            count += 1
        }
        defer { observer.cancel() }
        callback()
        manager.beginRecording(search)
        f.defaults.set(false, forKey: "windowSearchEnabled")
        manager.refreshAvailability()
        XCTAssertNil(manager.recording)
        XCTAssertNil(f.registrar.callbacks[f.second])
        XCTAssertNotNil(f.registrar.callbacks[f.first])
        callback()
        f.defaults.set(true, forKey: "windowSearchEnabled")
        manager.refreshAvailability()
        callback() // a stale event must not revive after re-registering the same key
        XCTAssertEqual(count, 1)
        try XCTUnwrap(f.registrar.callbacks[f.second])()
        XCTAssertEqual(count, 2)
        manager.stop()
        manager.start()
        XCTAssertEqual(manager.choices[search]?.key, f.second)
        XCTAssertNotNil(f.registrar.callbacks[f.second])
        manager.setEnabled(false, for: search)
        manager.stop()
        manager.start()
        XCTAssertNil(f.registrar.callbacks[f.second])
        XCTAssertNotNil(f.registrar.callbacks[f.first])
    }
}
