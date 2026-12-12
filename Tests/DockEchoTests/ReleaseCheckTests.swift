import XCTest
@testable import DockEcho

final class ReleaseCheckTests: XCTestCase {
    func testComparesPublicReleaseTagsNumericallyWithCurrentVersion() throws {
        let release = try XCTUnwrap(URL(string: "https://github.com/afk101/DockEcho/releases/tag/v1.10.0"))
        XCTAssertEqual(DockEchoRelease.result(status: 200, url: release, current: "1.9.9"), .available("v1.10.0"))
        XCTAssertEqual(DockEchoRelease.result(status: 200, url: release, current: "1.10.0"), .upToDate)
        XCTAssertEqual(DockEchoRelease.result(status: 200, url: release, current: "2.0.0"), .upToDate)
    }

    func testAbsentReleasesAreDifferentFromUnavailableOrUnexpectedResponses() throws {
        let releases = try XCTUnwrap(URL(string: "https://github.com/afk101/DockEcho/releases"))
        XCTAssertEqual(DockEchoRelease.result(status: 200, url: releases, current: "1.2.2"), .notPublished)
        XCTAssertEqual(DockEchoRelease.result(status: 403, url: releases, current: "1.2.2"), .unavailable)
        for address in [
            "https://example.org/afk101/DockEcho/releases/tag/v3.0.0",
            "https://github.com/other/DockEcho/releases/tag/v3.0.0",
            "https://github.com/afk101/DockEcho/releases/tag/v3.0.0-rc1",
            "https://github.com/afk101/DockEcho/releases/tag/abc"
        ] {
            XCTAssertEqual(DockEchoRelease.result(status: 200, url: URL(string: address), current: "1.2.2"), .unavailable)
        }
    }
}
