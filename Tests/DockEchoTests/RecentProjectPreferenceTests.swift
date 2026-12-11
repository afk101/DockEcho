import XCTest
@testable import DockEcho

final class RecentProjectPreferenceTests: XCTestCase {
    private func makeSuite() throws -> (String, UserDefaults) {
        let name = "DockEcho.RecentProjectPreferenceTests." + UUID().uuidString
        return (name, try XCTUnwrap(UserDefaults(suiteName: name)))
    }

    func testMissingValueAndExplicitLimits() throws {
        let (name, defaults) = try makeSuite()
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertEqual(defaults.vsCodeRecentProjectLimit, 5)
        XCTAssertNil(defaults.object(forKey: VSCodeRecentProjectLimit.key))

        for limit in Array(0...7) + [8, 10, 15, 20, 25, 499, 500] {
            defaults.vsCodeRecentProjectLimit = limit
            let reader = try XCTUnwrap(UserDefaults(suiteName: name))
            XCTAssertEqual(reader.object(forKey: VSCodeRecentProjectLimit.key) as? Int, limit)
            XCTAssertEqual(reader.vsCodeRecentProjectLimit, limit)
        }
    }

    func testInvalidWritesDoNotChangeTheLastChoice() throws {
        let (name, defaults) = try makeSuite()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.vsCodeRecentProjectLimit = 0
        for invalid in [-1, 501] {
            defaults.vsCodeRecentProjectLimit = invalid
            XCTAssertEqual(defaults.vsCodeRecentProjectLimit, 0)
        }
    }

    func testMalformedStoredValuesFallBackToFive() throws {
        let (name, defaults) = try makeSuite()
        defer { defaults.removePersistentDomain(forName: name) }
        for invalid: Any in [-1, 501, 2.5, "2", true] as [Any] {
            defaults.set(invalid, forKey: VSCodeRecentProjectLimit.key)
            XCTAssertEqual(defaults.vsCodeRecentProjectLimit, 5)
        }
    }
}
