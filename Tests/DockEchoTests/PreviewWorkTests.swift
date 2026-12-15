import AppKit
import XCTest
@testable import DockEcho

/// No controller, mouse events, permission checks, capture provider or running application.
final class PreviewWorkTests: XCTestCase {
    private typealias S = PrivacySample
    private let suite = "DockEcho.PreviewWork." + UUID().uuidString
    private lazy var defaults = UserDefaults(suiteName: suite)!
    private lazy var privacy = PreviewPrivacy(defaults: defaults) { _ in S.screens }
    private lazy var work = PreviewWork(privacy: privacy)

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    @MainActor func testAppChangeRetiresQueuedHoverAndBothImageGenerationsOnlyForThatApp() {
        work.watchImages(for: S.app)
        let show = DispatchWorkItem {}
        let batch = Task { @MainActor in }, zoom = Task { @MainActor in }
        work.pendingShow = show
        work.pendingCapture = batch
        work.zoomCapture = zoom
        work.zoomDeadline = PreviewZoomConstants.delay
        let old = work.isCurrent(), oldZoom = work.isCurrent(zoom: true)
        privacy.setAppMode(.titlesOnly, for: "org.sample.other")
        XCTAssertTrue(old() && oldZoom())
        XCTAssertFalse(show.isCancelled || batch.isCancelled || zoom.isCancelled)
        privacy.setAppMode(.titlesOnly, for: S.app)
        XCTAssertTrue(show.isCancelled && batch.isCancelled && zoom.isCancelled)
        XCTAssertNil(work.zoomDeadline)
        work.watchImages(for: S.app)
        let restricted = work.isCurrent()
        privacy.setAppMode(.standard, for: S.app)
        XCTAssertFalse(old() || oldZoom() || restricted())
        XCTAssertTrue(work.isCurrent()())
    }

    @MainActor func testChangingScopeAndBackInvalidatesQueuedAndInFlightResults() {
        let preferences = PreviewPreferences(defaults: defaults)
        preferences.onPanelInvalidation = work.hideNow
        let show = DispatchWorkItem {}
        work.pendingShow = show
        let capture = Task { @MainActor in }, zoom = Task { @MainActor in }
        work.pendingCapture = capture
        work.zoomCapture = zoom
        let query = work.isCurrent(), enlargement = work.isCurrent(zoom: true)
        preferences.scope = .all
        XCTAssertTrue(query() && enlargement())
        preferences.scope = .local
        XCTAssertTrue(show.isCancelled && capture.isCancelled && zoom.isCancelled)
        let local = work.isCurrent()
        preferences.scope = .all
        XCTAssertFalse(query())
        XCTAssertFalse(enlargement())
        XCTAssertFalse(local())
        XCTAssertTrue(work.isCurrent()())
    }

    @MainActor func testPrivacyImmediatelyClearsOffscreenContentAndPendingZoom() {
        _ = NSApplication.shared
        let view = PreviewContentView(frame: .zero)
        let info = WindowInfo(element: AXUIElementCreateApplication(-1), windowID: 0, pid: -1,
                              title: "测试样本", isMinimized: true)
        _ = view.show(appName: "样本", groups: [PreviewGroup(label: "本屏", windows: [info])],
                      placeholder: NSImage(), available: NSSize(width: 480, height: 360),
                      mode: .thumbnails, size: .medium)
        work.clearPanel = { view.clear() }
        work.zoomDeadline = PreviewZoomConstants.delay
        XCTAssertEqual(view.windows.count, 1)
        privacy.paused = true
        XCTAssertTrue(view.isEmpty)
        XCTAssertNil(work.zoomDeadline)
        XCTAssertFalse(privacy.policy().allowsPanel(on: S.left.id))
        privacy.paused = false
        XCTAssertTrue(view.isEmpty)
        XCTAssertTrue(privacy.policy().allowsPanel(on: S.left.id))
    }

    func testMenuEditCancelsQueuedHoverAndCloseRecheckWithoutDispatch() {
        let show = DispatchWorkItem {}, close = DispatchWorkItem {}
        work.pendingShow = show
        work.pendingCloseCheck = close
        let current = work.isCurrent()
        XCTAssertTrue(current())
        defaults.set([S.app], forKey: "excludedPreviewBundleIDs")
        XCTAssertTrue(show.isCancelled && close.isCancelled)
        XCTAssertNil(work.pendingShow)
        XCTAssertNil(work.pendingCloseCheck)
        XCTAssertFalse(current())
        XCTAssertFalse(privacy.policy().allowsPanel(on: S.left.id, bundleID: S.app))
        defaults.set([], forKey: "excludedPreviewBundleIDs")
        XCTAssertFalse(current())
        XCTAssertTrue(work.isCurrent()())
        XCTAssertTrue(privacy.policy().allowsPanel(on: S.left.id, bundleID: S.app))
    }

    @MainActor func testInFlightTasksCancelledAndLateTicketsStayInvalidAfterResume() {
        // These inert tasks cannot run until this synchronous main-actor test returns.
        let batch = Task { @MainActor in }, zoom = Task { @MainActor in }
        work.pendingCapture = batch
        work.zoomCapture = zoom
        let thumbnailTicket = work.isCurrent(), zoomTicket = work.isCurrent(zoom: true)
        XCTAssertTrue(thumbnailTicket() && zoomTicket())
        privacy.excludeDisplay(S.right.id, true)
        XCTAssertTrue(batch.isCancelled && zoom.isCancelled)
        XCTAssertNil(work.pendingCapture)
        XCTAssertNil(work.zoomCapture)
        XCTAssertFalse(thumbnailTicket())
        XCTAssertFalse(zoomTicket())
        XCTAssertFalse(privacy.policy().allowsSource(S.right.frame))
        privacy.excludeDisplay(S.right.id, false)
        XCTAssertFalse(thumbnailTicket())
        XCTAssertFalse(zoomTicket())
        XCTAssertTrue(privacy.policy().allowsSource(S.right.frame))
    }

    func testZoomLifetimeIsShorterThanPanelLifetimeAndMirrorChangesInvalidateBoth() {
        let panel = work.isCurrent(), oldZoom = work.isCurrent(zoom: true)
        work.cancelZoom()
        XCTAssertTrue(panel())
        XCTAssertFalse(oldZoom())
        let newZoom = work.isCurrent(zoom: true)
        XCTAssertTrue(newZoom())
        privacy.hideMirrors = true
        XCTAssertFalse(panel())
        XCTAssertFalse(newZoom())
        XCTAssertFalse(privacy.policy().allowsPanel(on: S.right.id))
        XCTAssertTrue(privacy.policy().allowsPanel(on: S.left.id))
    }
}
