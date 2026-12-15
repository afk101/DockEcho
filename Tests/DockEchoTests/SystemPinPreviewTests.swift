import XCTest
@testable import DockEcho

func systemTile(_ url: URL, identifier: String? = nil) -> [String: Any] {
    var data: [String: Any] = ["file-data": ["_CFURLString": url.absoluteString]]
    data["bundle-identifier"] = identifier
    return ["tile-type": "file-tile", "tile-data": data]
}

final class SystemPinPreviewTests: XCTestCase {
    private let fixtures = ToolApplications()

    override func tearDown() { fixtures.clean() }

    func testFirstValidInstallationsKeepDockOrderAndSkippedItemsHaveReasons() throws {
        let a = try fixtures.make("A", identifier: "test.a")
        let b = try fixtures.make("B", identifier: "test.b")
        let gone = fixtures.root.appendingPathComponent("失效.app")
        let tiles = [systemTile(TrashMenuConstants.finderURL), systemTile(a), systemTile(a),
                     systemTile(gone, identifier: "test.b"), systemTile(b, identifier: "test.b")]
        let preview = SystemPinPreview(tiles)
        XCTAssertEqual(preview.applications.map(\.url), [a, b])
        XCTAssertTrue(preview.applications.allSatisfy(\.isInstalledApp))
        XCTAssertEqual(preview.skipped.map(\.name), ["访达", "A", "失效"])
        XCTAssertEqual(preview.skipped.map(\.reason), [.finder, .duplicate, .unavailable])
        XCTAssertEqual(preview, SystemPinPreview(tiles))
        XCTAssertNotEqual(preview, SystemPinPreview(tiles.reversed()))
    }

    func testUntrustedTilesCannotSubstituteAnotherInstallationOrReserveASlot() throws {
        let a = try fixtures.make("甲/同名")
        let peer = try fixtures.make("乙/同名")
        let mismatch = systemTile(a, identifier: "test.elsewhere")
        let alias = fixtures.root.appendingPathComponent("替身.app")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: a)
        let list: [[String: Any]] = [
            mismatch, ["tile-type": "spacer-tile"], systemTile(fixtures.root),
            systemTile(URL(string: "https://example.invalid/Fake.app")!), systemTile(alias),
            ["tile-type": "directory-tile", "tile-data": systemTile(peer)["tile-data"]!],
            [:], systemTile(peer), systemTile(a)
        ]
        let preview = SystemPinPreview(list)
        XCTAssertEqual(preview.applications.map(\.url), [peer])
        XCTAssertEqual(preview.skipped.map(\.reason), [.unavailable, .notApp, .notApp, .unavailable,
                                                       .unavailable, .notApp, .unavailable, .duplicate])
        XCTAssertTrue(SystemPinPreview([]).applications.isEmpty)
    }

    func testReinstallAndExecutableReplacementChangeThePreviewAtTheSamePath() throws {
        let url = try fixtures.make("样例")
        let tiles = [systemTile(url)]
        let original = SystemPinPreview(tiles)
        let binary = url.appendingPathComponent("Contents/MacOS/Sample")
        try FileManager.default.moveItem(at: binary, to: fixtures.root.appendingPathComponent("旧程序"))
        _ = try fixtures.make("样例")
        let updated = SystemPinPreview(tiles)
        XCTAssertNotEqual(original, updated)
        try FileManager.default.moveItem(at: url, to: fixtures.root.appendingPathComponent("旧应用"))
        _ = try fixtures.make("样例")
        XCTAssertNotEqual(updated, SystemPinPreview(tiles))
    }
}
