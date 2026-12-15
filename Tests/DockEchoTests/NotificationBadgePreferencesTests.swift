import XCTest
@testable import DockEcho

final class NotificationBadgePreferencesTests: XCTestCase {
    func testLegacyAndUnknownBadgeModesPreserveOtherDisplaySettings() throws {
        let group = UUID()
        var record: [String: Any] = ["isEnabled": false, "runningItems": "local", "tileSize": 44,
                                     "pinSetID": group.uuidString, "hideOnOverlap": true]
        var expected = DisplayPreferences(isEnabled: false, tileSize: 44, runningItems: .local,
                                          hideOnOverlap: true, pinSetID: group)
        func decoded() throws -> DisplayPreferences {
            let data = try PropertyListSerialization.data(fromPropertyList: record, format: .binary, options: 0)
            return try PropertyListDecoder().decode(DisplayPreferences.self, from: data)
        }
        XCTAssertEqual(try decoded(), expected)
        XCTAssertEqual(try decoded().notificationBadge, .number)
        XCTAssertFalse(try decoded().includeSystemDots)
        record["includeSystemDots"] = "true"
        XCTAssertFalse(try decoded().includeSystemDots)
        expected.notificationBadge = .hidden
        for unknown in ["future-mode", 1, false] as [Any] {
            record["notificationBadge"] = unknown
            XCTAssertEqual(try decoded(), expected)
        }
    }

    func testDisplaySelectionPersistsLocallyAndResetsIndependently() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let portable = SettingsArchive(defaults: defaults).items
        DisplayPreferences(notificationBadge: .dot, includeSystemDots: true).save(for: "A", defaults: defaults)
        DisplayPreferences(notificationBadge: .hidden).save(for: "B", defaults: defaults)
        let reopened = try XCTUnwrap(UserDefaults(suiteName: suite))
        XCTAssertEqual(DisplayPreferences.load(for: "A", defaults: reopened).notificationBadge, .dot)
        XCTAssertTrue(DisplayPreferences.load(for: "A", defaults: reopened).includeSystemDots)
        XCTAssertFalse(DisplayPreferences.load(for: "B", defaults: reopened).includeSystemDots)
        XCTAssertEqual(DisplayPreferences.load(for: "B", defaults: reopened).notificationBadge, .hidden)
        XCTAssertEqual(SettingsArchive(defaults: reopened).items, portable)
        DisplayPreferences().save(for: "A", defaults: reopened)
        XCTAssertNil(defaults.object(forKey: DisplayPreferenceConstants.keyPrefix + "A"))
        XCTAssertEqual(DisplayPreferences.load(for: "A", defaults: defaults).notificationBadge, .number)
        XCTAssertFalse(DisplayPreferences.load(for: "A", defaults: defaults).includeSystemDots)
        XCTAssertEqual(DisplayPreferences.load(for: "B", defaults: defaults).notificationBadge, .hidden)
    }
}
