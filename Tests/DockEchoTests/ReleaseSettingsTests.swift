import XCTest
@testable import DockEcho

final class ReleaseSettingsTests: XCTestCase {
    func testCommandLineHostDoesNotSupplyDockEchoVersion() {
        XCTAssertEqual(DockEchoRelease.currentVersion, ReleaseConstants.fallbackVersion,
                       Bundle.main.bundleURL.lastPathComponent)
    }

    @MainActor func testManualChecksUseOnlyHeadersAndNeverOpenByThemselves() async throws {
        var requests: [URLRequest] = []
        var opened: [URL] = []
        let releases = ReleaseConstants.releasesURL
        var responseURL: URL? = releases
        let updates = ReleaseSettings(lookup: {
            await DockEchoRelease.check(current: "1.9.0") { request in
                requests.append(request)
                guard let responseURL else { throw URLError(.timedOut) }
                return HTTPURLResponse(url: responseURL, statusCode: 200, httpVersion: nil, headerFields: nil)!
            }
        }, open: { opened.append($0); return true })

        XCTAssertTrue(requests.isEmpty)
        XCTAssertNil(updates.result)
        await updates.check()
        XCTAssertEqual(updates.result, .notPublished)
        responseURL = releases.appendingPathComponent("tag/v1.9.0")
        await updates.check()
        XCTAssertEqual(updates.result, .upToDate)
        let page = releases.appendingPathComponent("tag/v1.10.0")
        responseURL = page
        await updates.check()
        XCTAssertEqual(updates.result, .available("v1.10.0"))
        XCTAssertEqual(updates.result?.pageURL, page)
        updates.confirmOpen(releases)
        XCTAssertTrue(opened.isEmpty)
        updates.confirmOpen(page)
        XCTAssertEqual(opened, [page])

        responseURL = nil
        await updates.check()
        XCTAssertEqual(updates.result, .unavailable)
        XCTAssertFalse(updates.checking)
        updates.confirmOpen(page)
        XCTAssertEqual(opened, [page], "A stale confirmation cannot open a previous result.")
        XCTAssertEqual(requests.count, 4)
        for request in requests {
            XCTAssertEqual(request.url?.absoluteString, "https://github.com/afk101/DockEcho/releases/latest")
            XCTAssertEqual(request.httpMethod, "HEAD")
            XCTAssertFalse(request.httpShouldHandleCookies)
        }
    }

    func testRedirectsAndConfirmationOnlyAllowCanonicalReleasePages() throws {
        let base = "https://github.com/afk101/DockEcho/releases"
        for address in [base, base + "/tag/v2.3.4"] {
            let url = try XCTUnwrap(URL(string: address))
            let request = try XCTUnwrap(DockEchoRelease.redirect(to: url))
            XCTAssertEqual(request.url, url)
            XCTAssertEqual(request.httpMethod, "HEAD")
            XCTAssertFalse(request.httpShouldHandleCookies)
        }
        for address in [
            "http://github.com/afk101/DockEcho/releases/tag/v1.2.3",
            "https://github.com.example.org/afk101/DockEcho/releases/tag/v1.2.3",
            "https://someone@github.com/afk101/DockEcho/releases/tag/v2.0.0",
            base + "/download/v2.0.0/DockEcho.zip", base + "/tag/v3.0.0?x=1", base + "/tag/v4.0.0#readme",
            base + "/tag/v2.3.4-beta", base + "/tag/v2.3.4/other", base + "/tag/v2%2E3%2E4"
        ] {
            let url = try XCTUnwrap(URL(string: address))
            XCTAssertNil(DockEchoRelease.redirect(to: url), address)
            XCTAssertEqual(DockEchoRelease.result(status: 200, url: url, current: "1.0.0"), .unavailable)
        }
        XCTAssertNil(DockEchoRelease.available("../other/v9.0.0").pageURL)
    }

    @MainActor func testFailedOpenIsVisibleAndClearedByNewCheck() async throws {
        let updates = ReleaseSettings(lookup: { .available("v2.0.0") }, open: { _ in false })
        await updates.check()
        updates.confirmOpen(try XCTUnwrap(updates.result?.pageURL))
        XCTAssertTrue(updates.openFailed)
        await updates.check()
        XCTAssertFalse(updates.openFailed)
    }
}
