import AppKit
import XCTest
@testable import DockEcho

/// No desktop access. AX tokens, the one-window server description and delayed
/// pixels are independent so each change can invalidate an otherwise good frame.
@MainActor final class PreviewZoomRefreshTests: XCTestCase {
    private typealias S = PrivacySample

    private func sample(_ privacy: PreviewPrivacy) -> PreviewZoomSource {
        let owner = WindowSearchApp(pid: 42, bundleID: S.app, name: "示例")
        let target = MoveTarget(element: AXUIElementCreateApplication(-1), pid: 42, windowID: 70)
        let context = WindowSearchContext(policy: privacy.policy(), destination: S.left.id, panel: S.left.frame)
        return PreviewZoomSource(owner: owner, target: target, context: context, sourceDisplay: S.left.id)
    }

    func testLiveIdentitySharingStateAndSourceAreAllRequired() {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let privacy = PreviewPrivacy(defaults: f.defaults) { _ in S.screens }
        privacy.hideMirrors = true
        let source = sample(privacy)
        let window = source.target
        var access = WindowPinAccess()
        access.current = { _ in true }
        access.windows = { _ in [window.element] }
        access.minimized = { _ in false }
        access.frame = { _, _, _ in S.left.frame }
        access.title = { _ in XCTFail("no titles needed"); return "" }
        var row: [String: Any] = [
            kCGWindowBounds as String: S.left.frame.dictionaryRepresentation,
            kCGWindowOwnerPID as String: NSNumber(value: window.pid),
            kCGWindowNumber as String: NSNumber(value: window.windowID),
            kCGWindowLayer as String: NSNumber(value: 0), kCGWindowAlpha as String: NSNumber(value: 1),
            kCGWindowIsOnscreen as String: true, kCGWindowSharingState as String: NSNumber(value: 1)
        ]
        func valid(_ id: CGWindowID = 70) -> Bool {
            source.verified(access: access, number: { _ in id }, describe: { _ in row })
        }
        XCTAssertTrue(valid())
        XCTAssertFalse(valid(0), "inferred ID")
        XCTAssertFalse(valid(71))
        row[kCGWindowSharingState as String] = NSNumber(value: 0)
        XCTAssertFalse(valid())
        row[kCGWindowSharingState as String] = nil
        XCTAssertFalse(valid())
        row[kCGWindowSharingState as String] = NSNumber(value: 2)
        XCTAssertTrue(valid())
        row[kCGWindowOwnerPID as String] = NSNumber(value: 43)
        XCTAssertFalse(valid())
        row[kCGWindowOwnerPID as String] = NSNumber(value: window.pid)
        row[kCGWindowBounds as String] = S.right.frame.dictionaryRepresentation
        XCTAssertFalse(valid(), "WindowServer already reports a different screen")
        row[kCGWindowBounds as String] = S.left.frame.dictionaryRepresentation
        XCTAssertTrue(valid())
        access.minimized = { _ in nil }
        XCTAssertFalse(valid())
        access.minimized = { _ in true }
        XCTAssertFalse(valid())
        access.minimized = { _ in false }
        access.frame = { _, _, _ in S.left.frame.offsetBy(dx: 1, dy: 0) }
        XCTAssertFalse(valid(), "one point on a protected display")
        access.frame = { _, _, _ in S.left.frame }
        access.windows = { _ in [AXUIElementCreateApplication(-2)] }
        XCTAssertFalse(valid(), "same ID but different AX member")
    }

    func testLateFrameNeverSurvivesSwitchReopenOrRestoredPrivacy() async throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let privacy = PreviewPrivacy(defaults: f.defaults) { _ in S.screens }
        let work = PreviewWork(privacy: privacy), source = sample(privacy)
        let image = try coverImage(CGSize(width: 5, height: 3))
        let retire: [() -> Void] = [
            work.cancelZoom, work.hideNow,
            { privacy.setAppMode(.titlesOnly, for: S.app); privacy.setAppMode(.standard, for: S.app) },
            { privacy.presentationProtected = true; privacy.presentationProtected = false },
            { privacy.noScreenCapture = true; privacy.noScreenCapture = false },
            { privacy.excludeDisplay(S.left.id, true); privacy.excludeDisplay(S.left.id, false) }
        ]
        for invalidate in retire {
            for afterSubmission in [false, true] {
                work.watchImages(for: S.app)
                let current = work.isCurrent(zoom: true)
                var submitted = false
                let result = await source.refreshedImage(while: current, capture: { target, allowed in
                    XCTAssertEqual(target.windowID, source.target.windowID)
                    await Task.yield()
                    if !afterSubmission { invalidate() }
                    guard await allowed() else { return nil }
                    submitted = true
                    await Task.yield()
                    invalidate()
                    return image
                }, verify: { _ in true })
                XCTAssertEqual(submitted, afterSubmission)
                XCTAssertNil(result, "restoring a rule cannot revive its previous generation")
            }
        }
    }

    func testChecksAfterSlowIdentityReadAndAgainOnDelivery() async throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let source = sample(PreviewPrivacy(defaults: f.defaults) { _ in S.screens })
        let image = try coverImage(CGSize(width: 3, height: 2))
        for stop in 1...4 {
            var visible = true, checks = 0, requests = 0
            let result = await source.refreshedImage(while: { visible }, capture: { _, allowed in
                guard await allowed() else { return nil }
                requests += 1
                return image
            }, verify: { _ in
                checks += 1
                await Task.yield()
                if checks == stop { visible = false }
                return true
            })
            XCTAssertEqual(requests, stop > 2 ? 1 : 0)
            XCTAssertEqual(result === image, stop > 3)
        }
    }

    func testFiveSecondRateLimitStartsAfterDeliveryAndNeverCatchesUp() {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let work = PreviewWork(privacy: PreviewPrivacy(defaults: f.defaults))
        for rate in PreviewRefreshRate.allCases {
            var requests = [Int]()
            work.scheduleRefresh(rate, after: 0)
            for tick in 1...5000 {
                let now = Double(tick) / 1000
                work.startZoomIfDue(at: now) {
                    requests.append(tick)
                    work.scheduleRefresh(rate, after: now)
                    return nil
                }
            }
            XCTAssertEqual(requests, Array(stride(from: 1000 / rate.rawValue, through: 5000, by: 1000 / rate.rawValue)))
            XCTAssertLessThanOrEqual(requests.count, 10)
            work.startZoomIfDue(at: 30) { work.scheduleRefresh(rate, after: 31); return nil }
            work.startZoomIfDue(at: 31.49) { XCTFail("late discovery must not shorten the interval"); return nil }
            work.cancelZoom()
            XCTAssertNil(work.zoomDeadline)
        }
    }
}
