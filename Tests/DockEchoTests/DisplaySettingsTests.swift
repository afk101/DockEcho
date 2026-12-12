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
}
