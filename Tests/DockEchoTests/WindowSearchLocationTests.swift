import AppKit
import XCTest
@testable import DockEcho

final class WindowSearchLocationTests: XCTestCase {
    private typealias S = PrivacySample

    func testUsesTheContainingDisplayAndCocoaCoordinates() throws {
        let offset = PreviewPrivacyDisplay(id: "upper", name: "同名屏",
            frame: NSRect(x: -1200, y: -640, width: 1200, height: 800))
        let screens = [S.right, offset]
        let top = ScreenGeometry.cocoa(fromQuartz: NSRect(x: -1200, y: 440, width: 300, height: 200), primaryHeight: 600)
        let a = try XCTUnwrap(WindowSearchLocation(frame: top, source: offset.id, displays: screens))
        XCTAssertEqual(a.relative, NSRect(x: 0, y: 0.75, width: 0.25, height: 0.25))
        XCTAssertEqual(a.aspectRatio, 1.5)
        let b = try XCTUnwrap(WindowSearchLocation(frame: NSRect(x: 675, y: 0, width: 225, height: 150),
                                                 source: S.right.id, displays: screens))
        XCTAssertEqual(b.relative, NSRect(x: 0.75, y: 0, width: 0.25, height: 0.25))
    }

    func testInvalidAmbiguousAndPartiallyOffscreenFramesHaveNoLocation() {
        let good = NSRect(x: -450, y: 100, width: 300, height: 200)
        for frame in [NSRect.zero, .infinite, .null, good.offsetBy(dx: -500, dy: 0),
                      good.offsetBy(dx: 151, dy: 0), NSRect(x: -120, y: 0, width: -40, height: 100),
                      NSRect(x: -200, y: CGFloat.nan, width: 100, height: 100)] {
            XCTAssertNil(WindowSearchLocation(frame: frame, source: S.left.id, displays: S.screens))
        }
        XCTAssertNil(WindowSearchLocation(frame: good, source: S.right.id, displays: S.screens))
        XCTAssertNil(WindowSearchLocation(frame: good, source: S.left.id, displays: [S.left, S.left]))
        let overlap = PreviewPrivacyDisplay(id: "extra", name: "屏幕", frame: good)
        XCTAssertNil(WindowSearchLocation(frame: good, source: S.left.id, displays: S.screens + [overlap]))
        XCTAssertNotNil(WindowSearchLocation(frame: S.left.frame, source: S.left.id, displays: S.screens))
    }

    @MainActor func testCatalogOnlyUsesAllowedGeometryAndKnownNonMinimizedState() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let privacy = PreviewPrivacy(defaults: f.defaults) { _ in S.screens }
        let app = WindowSearchApp(pid: 10, bundleID: S.app, name: "预览")
        let element = AXUIElementCreateApplication(app.pid)
        var frame = S.left.frame
        var reads = 0, titles = 0
        var state: Bool? = false
        let catalog = WindowSearchCatalog(windows: { _ in [element] }, frame: { _, _, _ in reads += 1; return frame },
            minimized: { _ in state }, title: { _ in titles += 1; return "同名" })
        func read() -> [WindowSearchResult] {
            let context = WindowSearchContext(policy: privacy.policy(), destination: S.left.id, panel: S.left.frame)
            return catalog.read(app, in: context) { false }
        }
        let result = try XCTUnwrap(read().first)
        XCTAssertEqual(result.location?.relative, NSRect(x: 0, y: 0, width: 1, height: 1))
        XCTAssertEqual(result.window.windowID, 0)
        XCTAssertEqual(reads, 1)
        for minimized in [true, nil] {
            state = minimized
            let unverified = try XCTUnwrap(read().first)
            XCTAssertNil(unverified.location)
            XCTAssertEqual(unverified.window.isMinimized, minimized ?? false)
        }
        state = false
        frame = frame.offsetBy(dx: 1, dy: 0)
        XCTAssertNil(try XCTUnwrap(read().first).location)
        XCTAssertEqual(titles, 4)
        privacy.hideMirrors = true
        XCTAssertTrue(read().isEmpty)
        privacy.excludeApp(S.app, true)
        frame = S.left.frame
        XCTAssertTrue(read().isEmpty)
        XCTAssertEqual(titles, 4)
    }

    @MainActor func testRestrictedSourcesUseTheLastAllowedFrameAfterSlowTitle() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let privacy = PreviewPrivacy(defaults: f.defaults) { _ in S.screens }
        privacy.hideMirrors = true
        let context = WindowSearchContext(policy: privacy.policy(), destination: S.left.id, panel: S.left.frame)
        let app = WindowSearchApp(pid: 10, bundleID: S.app, name: "预览")
        var frame = S.left.frame
        var reads = 0
        let catalog = WindowSearchCatalog(windows: { [AXUIElementCreateApplication($0)] },
            frame: { _, _, _ in reads += 1; return frame }, minimized: { _ in false }, title: { _ in
                frame = NSRect(x: -900, y: 300, width: 450, height: 300)
                return "慢标题"
            })
        let result = try XCTUnwrap(catalog.read(app, in: context) { false }.first)
        XCTAssertEqual(result.location?.relative, NSRect(x: 0, y: 0.5, width: 0.5, height: 0.5))
        XCTAssertEqual(reads, 2)
    }
}
