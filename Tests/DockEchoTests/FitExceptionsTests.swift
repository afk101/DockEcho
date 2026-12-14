import XCTest
@testable import DockEcho

final class FitExceptionsTests: XCTestCase {
    private let suite = "DockEcho.FitExceptions." + UUID().uuidString
    private lazy var defaults = UserDefaults(suiteName: suite)!

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    func testOldDefaultsAndPreviewExclusionsAreIndependent() throws {
        let master = GeneralPreference.keepWindowsClearOfDock
        let preview = PreviewPrivacyKeys.applications
        defaults.set(["org.example.Preview"], forKey: preview)
        let initial = try XCTUnwrap(FitExceptions(defaults))
        XCTAssertTrue(initial.bundleIDs.isEmpty)
        XCTAssertNil(defaults.object(forKey: FitExceptions.key))
        XCTAssertTrue(initial.set("org.example.A", excluded: true, in: defaults))
        XCTAssertTrue(master.value(in: defaults))
        XCTAssertNil(defaults.object(forKey: master.key))
        defaults.set(false, forKey: master.key)
        let reopened = try XCTUnwrap(UserDefaults(suiteName: suite))
        let list = try XCTUnwrap(FitExceptions(reopened))
        XCTAssertTrue(list.contains("org.example.a"))
        XCTAssertFalse(list.contains("org.example.A.preview"))
        XCTAssertFalse(list.set("org.example.a", excluded: true, in: reopened))
        XCTAssertEqual(list.bundleIDs, ["org.example.A"])
        XCTAssertTrue(list.set("org.example.A", excluded: false, in: reopened))
        XCTAssertEqual(FitExceptions(defaults), initial)
        XCTAssertFalse(master.value(in: defaults))
        XCTAssertEqual(defaults.stringArray(forKey: preview), ["org.example.Preview"])
    }

    func testNoStaleOrProtectedEdit() throws {
        let initial = try XCTUnwrap(FitExceptions(defaults))
        XCTAssertFalse(initial.set(" ", excluded: true, in: defaults))
        XCTAssertTrue(initial.set("org.example.B", excluded: true, in: defaults))
        XCTAssertFalse(initial.set("org.example.A", excluded: true, in: defaults))
        defaults.set(true, forKey: PreviewPrivacyKeys.presentation)
        let protected = try XCTUnwrap(FitExceptions(defaults))
        XCTAssertFalse(protected.set("org.example.B", excluded: false, in: defaults))
        XCTAssertEqual(defaults.stringArray(forKey: FitExceptions.key), ["org.example.B"])
    }

    func testDuplicateAndDamagedListsAreNotRewrittenOnRead() {
        let raw = ["org.example.A", "org.example.B", "org.example.a"]
        defaults.set(raw, forKey: FitExceptions.key)
        XCTAssertEqual(FitExceptions(defaults)?.bundleIDs, Array(raw.prefix(2)))
        XCTAssertEqual(defaults.stringArray(forKey: FitExceptions.key), raw)
        defaults.set(["org.example.A", ""], forKey: FitExceptions.key)
        XCTAssertNil(FitExceptions(defaults))
        defaults.set(7, forKey: FitExceptions.key)
        XCTAssertNil(FitExceptions(defaults))
        XCTAssertEqual(defaults.integer(forKey: FitExceptions.key), 7)
    }
}
