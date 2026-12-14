import XCTest
@testable import DockEcho

final class RunningExclusionPreferencesTests: XCTestCase {
    func testEditingAnExistingDisplayKeepsOnlyBundleIDsAndDoesNotChangeTheArchive() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let portable = SettingsArchive(defaults: defaults).items
        let key = DisplayPreferenceConstants.keyPrefix + "A"
        let record: [String: Any] = [
            "isEnabled": true, "runningItems": "local", "hidesRunningApps": true,
            "excludedRunningAppIDs": ["com.example.Editor", "com.example.Editor", "", "/Applications/Private.app",
                                      "file:///secret", TrashMenuConstants.finderID]
        ]
        defaults.set(try PropertyListSerialization.data(fromPropertyList: record, format: .binary, options: 0),
                     forKey: key)
        var profile = DisplayPreferences.load(for: "A", defaults: defaults)
        profile.orientation = .left
        profile.save(for: "A", defaults: defaults)
        let bytes = try XCTUnwrap(defaults.data(forKey: key))
        let saved = try PropertyListSerialization.propertyList(from: bytes, format: nil) as? [String: Any]
        XCTAssertEqual(saved?["hidesRunningApps"] as? Bool, true)
        XCTAssertEqual(saved?["excludedRunningAppIDs"] as? [String], ["com.example.Editor"])
        XCTAssertEqual(SettingsArchive(defaults: defaults).items, portable)
    }

    func testLegacyAndDamagedFieldsPreserveExistingChoicesAndResetOnlyOneDisplay() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let group = UUID()
        let key = DisplayPreferenceConstants.keyPrefix + "A"
        var record: [String: Any] = ["isEnabled": false, "runningItems": "local", "pinSetID": group.uuidString]
        let original = DisplayPreferences(isEnabled: false, runningItems: .local, pinSetID: group)
        for malformed in [false, true] {
            if malformed {
                record["hidesRunningApps"] = "yes"
                record["excludedRunningAppIDs"] = [42]
            }
            defaults.set(try PropertyListSerialization.data(fromPropertyList: record, format: .binary, options: 0),
                         forKey: key)
            XCTAssertEqual(DisplayPreferences.load(for: "A", defaults: defaults), original)
        }
        var profile = original
        XCTAssertFalse(profile.hidesRunningApps)
        XCTAssertTrue(profile.excludedRunningAppIDs.isEmpty)
        profile.excludedRunningAppIDs = ["com.example.Editor", "/private/test.app"]
        profile.hidesRunningApps = true
        profile.save(for: "B", defaults: defaults)
        profile.hidesRunningApps = false
        profile.save(for: "A", defaults: defaults)
        let reopened = try XCTUnwrap(UserDefaults(suiteName: suite))
        let paused = DisplayPreferences.load(for: "A", defaults: reopened)
        XCTAssertTrue(paused.hiddenRunningIDs.isEmpty)
        XCTAssertEqual(paused.excludedRunningAppIDs, ["com.example.Editor"])
        DisplayPreferences().save(for: "A", defaults: reopened)
        XCTAssertNil(defaults.object(forKey: key))
        XCTAssertEqual(DisplayPreferences.load(for: "B", defaults: defaults).hiddenRunningIDs, ["com.example.Editor"])
    }
}
