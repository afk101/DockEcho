import AppKit
import XCTest
@testable import DockEcho

final class DisplaySettingsTests: XCTestCase {
    @MainActor func testMissingRecentModeFollowsSystemButDamagedValuesHideWithoutRewriting() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let key = DisplayPreferenceConstants.keyPrefix + "A"
        var record: [String: Any] = ["runningItems": "local", "tileSize": 48]
        let cases: [(Any?, RecentAppMode)] = [(nil, .system), ("system", .system), ("hidden", .hidden),
            ("future", .hidden), ("", .hidden), (true, .hidden), (1, .hidden), (["system"], .hidden)]
        for (value, mode) in cases {
            record["recentApps"] = value
            let data = try PropertyListSerialization.data(fromPropertyList: record, format: .binary, options: 0)
            f.defaults.set(data, forKey: key)
            XCTAssertEqual(DisplayPreferences.load(for: "A", defaults: f.defaults),
                           DisplayPreferences(tileSize: 48, runningItems: .local, recentApps: mode))
            XCTAssertEqual(f.defaults.data(forKey: key), data)
        }
    }

    func testInvalidLayoutFieldsOnlyResetTheirOwnOverridesWithoutRewritingTheDisplay() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = DisplayPreferenceConstants.keyPrefix + "B"
        let group = UUID()
        let record: [String: Any] = [
            "isEnabled": false, "orientation": "left", "autohide": true, "tileSize": 48,
            "notificationBadge": "hidden", "runningItems": "local", "hideOnOverlap": true,
            "pinSetID": group.uuidString, "hidesRunningApps": true, "excludedRunningAppIDs": ["example.app"]
        ]
        let cases: [[String: Any]] = [
            ["orientation": "top"], ["autohide": 1], ["tileSize": "48"], ["tileSize": 129],
            ["iconSpacing": "future"], ["iconSpacing": 1], ["iconSpacing": ["loose"]],
            ["orientation": 1, "autohide": "yes", "tileSize": false]
        ]
        for invalid in cases {
            let value = record.merging(invalid) { _, bad in bad }
            let data = try PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
            defaults.set(data, forKey: key)
            let expected = DisplayPreferences(isEnabled: false, orientation: invalid["orientation"] == nil ? .left : nil,
                autohide: invalid["autohide"] == nil ? true : nil, tileSize: invalid["tileSize"] == nil ? 48 : nil,
                runningItems: .local, hideOnOverlap: true, pinSetID: group, hidesRunningApps: true,
                excludedRunningAppIDs: ["example.app"], notificationBadge: .hidden)
            XCTAssertEqual(DisplayPreferences.load(for: "B", defaults: defaults), expected, "\(invalid)")
            XCTAssertEqual(defaults.data(forKey: key), data)
        }
    }

    func testMissingEnablementUsesLegacyDefaultButUnreadableEnablementKeepsTheCopyOff() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = DisplayPreferenceConstants.keyPrefix + "B"
        var record: [String: Any] = ["orientation": "right", "notificationBadge": "future"]
        let cases: [(Any?, Bool)] = [(nil, true), ("true", false), (1, false)]
        for (value, enabled) in cases {
            record["isEnabled"] = value
            let data = try PropertyListSerialization.data(fromPropertyList: record, format: .binary, options: 0)
            defaults.set(data, forKey: key)
            let expected = DisplayPreferences(isEnabled: enabled, orientation: .right, notificationBadge: .hidden)
            XCTAssertEqual(DisplayPreferences.load(for: "B", defaults: defaults), expected)
            XCTAssertEqual(defaults.data(forKey: key), data)
        }
        defaults.set(Data([1]), forKey: key)
        XCTAssertEqual(DisplayPreferences.load(for: "B", defaults: defaults), DisplayPreferences())
        XCTAssertEqual(defaults.data(forKey: key), Data([1]))
    }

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
