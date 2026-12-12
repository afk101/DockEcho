import AppKit
import XCTest
@testable import DockEcho

final class DisplaySettingsTests: XCTestCase {
    func testEachScreenRetainsItsLayoutAndCanReturnToFollowingTheDock() throws {
        let name = "DockEcho.DisplaySettingsTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let system = DockSettings(tileSize: 72, orientation: .right)
        let left = DisplayPreferences(isEnabled: false, orientation: .left, autohide: true, tileSize: 40)
        left.save(for: "left", defaults: defaults)
        let reopened = try XCTUnwrap(UserDefaults(suiteName: name))
        let preferences = DisplayPreferences.load(for: "left", defaults: reopened)
        XCTAssertFalse(preferences.isEnabled)
        let copy = preferences.applying(to: system)
        XCTAssertEqual(copy.orientation, .left)
        XCTAssertEqual(copy.tileSize, 40)
        XCTAssertTrue(copy.autohide)
        XCTAssertEqual(DisplayPreferences.load(for: "right", defaults: reopened).applying(to: system), system)

        DisplayPreferences().save(for: "left", defaults: reopened)
        var newDock = system
        newDock.tileSize = 30
        let reset = DisplayPreferences.load(for: "left", defaults: defaults)
        XCTAssertTrue(reset.isEnabled)
        XCTAssertEqual(reset.applying(to: newDock), newDock)
    }

    @MainActor func testMovingOrUnpluggingTheNativeDockPreservesDisabledScreens() {
        func targets(_ displays: [CGDirectDisplayID], real: CGDirectDisplayID?, covered: CGDirectDisplayID?,
                     enabled: Set<CGDirectDisplayID> = [1, 3]) -> Set<CGDirectDisplayID> {
            DockController.mirrorTargets(connected: displays, native: real, covered: covered, enabled: enabled)
        }
        XCTAssertEqual(targets([1, 2, 3], real: nil, covered: nil), [3])
        XCTAssertEqual(targets([1, 2, 3], real: 3, covered: 1), [1])
        XCTAssertEqual(targets([1, 2, 3], real: 3, covered: 3), [1, 3])
        XCTAssertEqual(targets([1, 2, 3], real: 2, covered: 2), [1, 3])
        XCTAssertEqual(targets([1, 2, 3], real: 3, covered: 3, enabled: []), [])
        XCTAssertEqual(targets([1, 2], real: 3, covered: 3), [])
        XCTAssertEqual(targets([2, 1], real: 3, covered: nil), [1])
    }

    @MainActor func testCopyChangesEdgeAndReleasesSpaceWhileAutoHidden() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let window = DockWindow()
        let item = DockItem(id: "Finder", url: URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app"),
                            name: "Finder", isRunning: true, kind: .app)
        var preferences = DisplayPreferences(orientation: .left, autohide: false, tileSize: 40)
        let original = DockSettings(orientation: .bottom)
        window.update(items: [item], settings: preferences.applying(to: original), on: screen)
        let reservation = try XCTUnwrap(window.reservation)
        XCTAssertEqual(reservation.orientation, .left)
        XCTAssertEqual(reservation.inset, 60.8, accuracy: 0.01)
        XCTAssertLessThan(window.frame.midX, screen.frame.midX)
        preferences.orientation = .right
        preferences.autohide = true
        window.update(items: [item], settings: preferences.applying(to: original), on: screen)
        XCTAssertGreaterThan(window.frame.midX, screen.frame.midX)
        XCTAssertNil(window.reservation)
        XCTAssertEqual(window.alphaValue, 0)
        XCTAssertTrue(window.ignoresMouseEvents)
        window.update(items: [item], settings: DisplayPreferences().applying(to: original), on: screen)
        XCTAssertEqual(window.reservation?.orientation, .bottom)
        XCTAssertEqual(window.alphaValue, 1)
    }
}
