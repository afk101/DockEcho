import AppKit
import XCTest
@testable import DockEcho

/// Supplement the Mac's first screen with local NSScreen objects, never a virtual display driver.
final class SampleScreen: NSScreen {
    let number: CGDirectDisplayID
    let bounds: NSRect
    init(_ number: CGDirectDisplayID, _ bounds: NSRect) {
        self.number = number
        self.bounds = bounds
        super.init()
    }
    override var frame: NSRect { bounds }
    override var visibleFrame: NSRect { bounds }
    override var deviceDescription: [NSDeviceDescriptionKey: Any] { [NSDeviceDescriptionKey("NSScreenNumber"): number] }
}

private final class MovingDock: DockMonitoring, DockCovering {
    var visibleDock: VisibleDock?
    var dockDisplay: CGDirectDisplayID? { visibleDock?.displayID }
    var coveredDisplay: CGDirectDisplayID?
    var onVisibilityChange: (() -> Void)?
    var requested: DockCoverRegion?
    var diagnostics: String { "sample" }
    func badgeLabels() -> [String: String] { [:] }
    func trackBounds(_ enabled: Bool) {}
    func update(_ region: DockCoverRegion?) {
        requested = region
        if region == nil { coveredDisplay = nil }
    }
    func move(to screen: NSScreen) {
        let frame = ScreenGeometry.quartz(fromCocoa: screen.frame)
        visibleDock = VisibleDock(displayID: ScreenGeometry.displayID(screen), pid: 1,
                                  frame: CGRect(x: frame.midX - 240, y: frame.maxY - 68, width: 480, height: 64))
    }
}

@MainActor
final class OverlapFixture {
    let suite: String
    let defaults: UserDefaults
    let privacy: PreviewPrivacy
    let host: DockController
    fileprivate let dock = MovingDock()
    let main: NSScreen
    let left: NSScreen
    let right: NSScreen
    var screens: [NSScreen]
    let item = DockItem(id: "Notes", url: URL(fileURLWithPath: "/System/Applications/Notes.app"),
                        name: "备忘录", isRunning: true, kind: .app)
    var copies: [CGDirectDisplayID: DockWindow] = [:]

    init(suite: String = UUID().uuidString, reopening: Bool = false) throws {
        _ = NSApplication.shared
        self.suite = suite
        main = try XCTUnwrap(NSScreen.screens.first)
        left = SampleScreen(0xBA01, main.frame.offsetBy(dx: -main.frame.width, dy: 100))
        right = SampleScreen(0xBA02, main.frame.offsetBy(dx: main.frame.width, dy: 0))
        screens = [main, left, right]
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        privacy = PreviewPrivacy(defaults: defaults)
        dock.move(to: right)
        var capture: ((DockWindow) -> Void)?
        host = DockController(realDock: dock, defaults: defaults, cover: dock, privacy: privacy) { capture?($0) }
        capture = { [weak self] window in
            XCTAssertFalse(window.isVisible)
            self?.copies[window.displayID] = window
        }
        host.connectedScreens = { [unowned self] in self.screens }
        if reopening { sample([left], covering: left) } else { prohibit() }
        host.observeDisplayPreferences()
        apply()
    }

    func apply() { host.applyDockSnapshot(DockSettings(), items: [item]) }
    func save(_ profile: DisplayPreferences, _ screen: NSScreen) {
        profile.save(for: ScreenGeometry.displayKey(screen), defaults: defaults)
    }

    func prohibit() {
        host.readWindows = { _, _, _ in XCTFail("unexpected window read"); return nil }
    }

    func sample(_ screens: [NSScreen], covering target: NSScreen? = nil) {
        let expected = Set(screens.map(ScreenGeometry.displayID))
        let hit = target.map(ScreenGeometry.displayID)
        host.readWindows = { _, displays, shelves in
            XCTAssertFalse(Thread.isMainThread)
            XCTAssertEqual(Set(shelves.keys), expected)
            var rows = [[String: Any]]()
            if let hit, let shelf = shelves[hit] {
                rows.append(RunningSample.row(shelf.midX - 150, y: shelf.midY - 120))
            }
            return DockWindowCounts.counts(in: rows, owners: [1: "Notes"], displays: displays, shelves: shelves)
        }
    }

    func finish() async throws {
        let read = try XCTUnwrap(host.countRefresh)
        await read.value
        XCTAssertNil(host.countRefresh)
    }

    func confirm() async throws {
        try await Task.sleep(nanoseconds: 310_000_000)
        host.refreshWindowCounts()
        try await finish()
        let now = Date()
        let away = NSPoint(x: main.frame.midX, y: main.frame.midY)
        for copy in copies.values {
            copy.autohideTick(mouse: away, now: now)
            copy.autohideTick(mouse: away, now: now.addingTimeInterval(0.2))
        }
    }

    func close(clear: Bool = true) {
        host.copiesHidden = true
        if clear { defaults.removePersistentDomain(forName: suite) }
    }
}

@MainActor
final class OverlapControllerTests: XCTestCase {
    func testPendingFitCannotReuseAReservationAfterAModeOrNativeDisplayChange() async throws {
        let f = try OverlapFixture()
        defer { f.close() }
        let fitter = WindowFitter() // Do not start the timer or touch AX.
        fitter.reservations = { f.host.reservations() }
        let previous = try XCTUnwrap(f.host.reservations().first)
        XCTAssertTrue(fitter.stillReserves(previous))
        f.sample([f.main])
        f.save(DisplayPreferences(hideOnOverlap: true), f.main)
        XCTAssertFalse(fitter.stillReserves(previous))
        try await f.finish()
        f.prohibit()
        f.save(DisplayPreferences(), f.main)
        XCTAssertTrue(fitter.stillReserves(previous))
        f.dock.move(to: f.main)
        f.apply()
        XCTAssertFalse(fitter.stillReserves(previous))
    }

    func testOneSnapshotForBothCopiesAndCountsAndPerScreenReservations() async throws {
        let f = try OverlapFixture()
        defer { f.close() }
        let main = try XCTUnwrap(f.copies[ScreenGeometry.displayID(f.main)])
        let left = try XCTUnwrap(f.copies[ScreenGeometry.displayID(f.left)])
        XCTAssertEqual(f.copies.count, 2)
        XCTAssertNotNil(main.reservation)
        f.host.refreshWindowCounts()
        XCTAssertNil(f.host.countRefresh)
        f.sample([f.left], covering: f.left)
        f.save(DisplayPreferences(orientation: .left, hideOnOverlap: true), f.left)
        try await f.finish()
        XCTAssertLessThan(try XCTUnwrap(left.overlapShelf).maxX, 0)
        XCTAssertEqual(f.host.reservations().map(\.screenFrame), [f.main.frame])
        f.sample([f.main, f.left], covering: f.left)
        f.save(DisplayPreferences(autohide: true, hideOnOverlap: true), f.main)
        try await f.finish()
        XCTAssertTrue(f.host.reservations().isEmpty)
        XCTAssertFalse(main.ignoresMouseEvents)
        DockAppearance(showsWindowCounts: true).save(defaults: f.defaults)
        XCTAssertNil(f.host.countRefresh)
        try await f.confirm()
        XCTAssertTrue(left.ignoresMouseEvents)
        XCTAssertFalse(main.ignoresMouseEvents)
        for window in [main, left] {
            XCTAssertEqual((window.contentView as? DockRootView)?.icons.windowCounts, ["Notes": 1])
        }
        f.sample([f.main], covering: f.main)
        f.save(DisplayPreferences(), f.left)
        try await f.finish()
        XCTAssertNil(left.overlapShelf)
        XCTAssertFalse(left.ignoresMouseEvents)
        try await f.confirm()
        XCTAssertTrue(main.ignoresMouseEvents)
        f.sample([])
        f.save(DisplayPreferences(autohide: true), f.main)
        try await f.finish()
        XCTAssertTrue(main.ignoresMouseEvents)
        XCTAssertNil(main.reservation)
        f.prohibit()
        DockAppearance().save(defaults: f.defaults)
        f.save(DisplayPreferences(), f.main)
        f.host.refreshWindowCounts()
        XCTAssertNil(f.host.countRefresh)
        XCTAssertFalse(main.ignoresMouseEvents)
        XCTAssertNotNil(main.reservation)
    }

    func testNativeDockHandoffVetoesBackdropAndReconnectionRequiresNewEvidence() async throws {
        let f = try OverlapFixture()
        defer { f.close() }
        let id = ScreenGeometry.displayID(f.main)
        let display = DisplayChoice(id: ScreenGeometry.displayKey(f.main), name: "样本", frame: f.main.frame)
        let initial = try XCTUnwrap(f.copies[id])
        f.host.includePrimaryScreen = true
        f.sample([f.main], covering: f.main)
        f.save(DisplayPreferences(hideOnOverlap: true), f.main)
        try await f.finish()
        try await f.confirm()
        XCTAssertTrue(initial.ignoresMouseEvents)
        f.prohibit()
        f.dock.move(to: f.main)
        f.apply()
        XCTAssertNil(f.dock.requested)
        XCTAssertNil(f.host.countRefresh)
        f.dock.coveredDisplay = id // An old backing becoming ready cannot authorize this copy.
        f.dock.onVisibilityChange?()
        XCTAssertEqual(f.host.copyStatus(for: display), .nativeOverlap)
        XCTAssertFalse(f.host.diagnostics().contains { $0.hasPrefix("Copy on display \(id):") })
        f.save(DisplayPreferences(), f.main)
        XCTAssertEqual(f.dock.requested?.displayID, id)
        f.save(DisplayPreferences(hideOnOverlap: true), f.main)
        XCTAssertNil(f.dock.requested)
        f.sample([f.main], covering: f.main)
        f.dock.move(to: f.left)
        f.apply()
        try await f.finish()
        let returned = try XCTUnwrap(f.copies[id])
        XCTAssertFalse(returned === initial)
        XCTAssertFalse(returned.ignoresMouseEvents)
        f.prohibit()
        f.screens = [f.main] // The native Dock's last display disappeared. Fall back to primary.
        f.apply()
        XCTAssertEqual(f.host.copyStatus(for: display), .fallback)
        XCTAssertNil(f.host.countRefresh)
        XCTAssertTrue(f.host.reservations().isEmpty)
        f.sample([f.main])
        f.screens = [f.main, f.left]
        f.apply()
        try await f.finish()
        XCTAssertEqual(f.host.copyStatus(for: display), .unknown, "A laid-out but unordered window is not shown")
        XCTAssertFalse(f.copies[id] === returned)
        XCTAssertEqual(f.copies[id]?.alphaValue, 1)
    }

    func testTemporaryHideAndPresentationCancelLateWorkWithoutChangingTheProfile() async throws {
        let f = try OverlapFixture()
        defer { f.close() }
        let profile = DisplayPreferences(autohide: true, hideOnOverlap: true)
        f.sample([f.main], covering: f.main)
        f.save(profile, f.main)
        try await f.finish()
        try await f.confirm()
        let id = ScreenGeometry.displayID(f.main)
        let copy = try XCTUnwrap(f.copies[id])
        XCTAssertTrue(copy.ignoresMouseEvents)
        let entered = expectation(description: "one shared read")
        entered.assertForOverFulfill = true
        let resume = DispatchSemaphore(value: 0)
        f.host.readWindows = { _, _, shelves in
            entered.fulfill()
            XCTAssertEqual(resume.wait(timeout: .now() + 3), .success)
            return DockWindowCounts.counts(in: [RunningSample.row(0)], owners: [1: "Notes"], shelves: shelves)
        }
        f.host.refreshWindowCounts()
        let stale = try XCTUnwrap(f.host.countRefresh)
        await fulfillment(of: [entered], timeout: 1)
        f.host.refreshWindowCounts()
        f.privacy.presentationProtected = true
        f.prohibit()
        XCTAssertTrue(stale.isCancelled)
        XCTAssertFalse(copy.ignoresMouseEvents)
        XCTAssertNil(copy.reservation)
        f.host.refreshWindowCounts()
        XCTAssertNil(f.host.countRefresh)
        f.host.copiesHidden = true
        f.privacy.presentationProtected = false
        XCTAssertNil(f.host.countRefresh)
        XCTAssertTrue(f.host.reservations().isEmpty)
        f.sample([f.main], covering: f.main)
        f.host.copiesHidden = false
        try await f.finish()
        let restored = try XCTUnwrap(f.copies[id])
        XCTAssertFalse(restored === copy)
        resume.signal()
        await stale.value
        XCTAssertEqual(restored.alphaValue, 1)
        XCTAssertEqual(DisplayPreferences.load(for: ScreenGeometry.displayKey(f.main), defaults: f.defaults), profile)
        try await f.confirm()
        XCTAssertTrue(restored.ignoresMouseEvents)
        f.host.readWindows = { _, _, _ in nil }
        f.host.refreshWindowCounts()
        try await f.finish()
        XCTAssertFalse(restored.ignoresMouseEvents)
        XCTAssertEqual(restored.alphaValue, 1)
        // A fade that was already in flight must not put the old hidden state back.
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(restored.alphaValue, 1)
    }
}
