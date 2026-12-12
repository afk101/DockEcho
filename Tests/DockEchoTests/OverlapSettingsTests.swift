import SwiftUI
import XCTest
@testable import DockEcho

@MainActor
final class OverlapSettingsTests: XCTestCase {
    func testPerDisplaySwitchSurvivesEditingAnotherField() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = DisplayPreferenceConstants.keyPrefix + "A"
        let data = try PropertyListSerialization.data(fromPropertyList: [
            "isEnabled": true, "hideOnOverlap": true, "autohide": true
        ], format: .binary, options: 0)
        defaults.set(data, forKey: key)
        var profile = DisplayPreferences.load(for: "A", defaults: defaults)
        profile.orientation = .left
        profile.save(for: "A", defaults: defaults)
        let saved = try XCTUnwrap(defaults.data(forKey: key))
        let value = try PropertyListSerialization.propertyList(from: saved, format: nil) as? [String: Any]
        XCTAssertEqual(value?["hideOnOverlap"] as? Bool, true)
        XCTAssertEqual(value?["autohide"] as? Bool, true)
        XCTAssertFalse(DisplayPreferences.load(for: "B", defaults: defaults).hideOnOverlap)
        DisplayPreferences().save(for: "A", defaults: defaults)
        XCTAssertNil(defaults.object(forKey: key))
    }

    func testEarlierOrInvalidFlagDoesNotChangeExistingPreferences() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var values: [String: Any] = ["isEnabled": false, "orientation": "right", "tileSize": 32,
                                     "runningItems": "local", "autohide": false]
        for malformed in [false, true] {
            if malformed { values["hideOnOverlap"] = "yes" }
            let data = try PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0)
            defaults.set(data, forKey: DisplayPreferenceConstants.keyPrefix + "A")
            let profile = DisplayPreferences.load(for: "A", defaults: defaults)
            XCTAssertFalse(profile.hideOnOverlap)
            XCTAssertEqual(profile, DisplayPreferences(isEnabled: false, orientation: .right, autohide: false,
                                                       tileSize: 32, runningItems: .local))
        }
    }
}
