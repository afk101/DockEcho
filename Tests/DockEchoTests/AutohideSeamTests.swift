import AppKit
import XCTest
@testable import DockEcho

@MainActor
final class AutohideSeamTests: XCTestCase {
    private let frame = NSRect(x: -1200, y: -300, width: 1000, height: 800)
    private let f = ShortcutFixture()
    private var screens: [NSScreen] = []
    private var pointer = NSPoint.zero

    override func tearDown() {
        MainActor.assumeIsolated { f.cleanUp() }
    }

    private func copy(_ settings: DockSettings, neighbors: [NSScreen]) -> DockWindow {
        _ = NSApplication.shared
        let screen = SampleScreen(10, frame)
        screens = [screen] + neighbors
        let copy = DockWindow(defaults: f.defaults, mouseLocation: { [unowned self] in self.pointer })
        copy.revealScreens = { [unowned self] in self.screens }
        copy.update(items: DockPreviewSample.items, settings: settings, on: screen, style: DockStyle(reduceMotion: true))
        return copy
    }

    private func tick(_ copy: DockWindow, _ point: NSPoint, _ time: Double, shown: Bool = false,
                      recheck: NSPoint? = nil, line: UInt = #line) {
        pointer = recheck ?? point
        copy.autohideTick(mouse: point, now: Date(timeIntervalSinceReferenceDate: time))
        XCTAssertEqual(copy.alphaValue, shown ? 1 : 0, "t=\(time)", line: line)
        XCTAssertEqual(copy.ignoresMouseEvents, !shown, line: line)
    }

    func testQuickCrossingDoesNotWakeTheCopyBesideTheNativeDockDisplay() throws {
        let f = try OverlapFixture()
        defer { f.close() }
        f.host.readReduceMotion = { true }
        f.save(DisplayPreferences(orientation: .right, autohide: true, revealDelay: .immediate), f.main)
        let copy = try XCTUnwrap(f.copies[ScreenGeometry.displayID(f.main)])
        let edge = NSPoint(x: f.main.frame.maxX - 1, y: copy.frame.midY)
        let across = NSPoint(x: edge.x + 2, y: edge.y)
        for (time, point) in [(0.0, edge), (0.099, edge), (0.1, across), (0.2, across)] {
            copy.autohideTick(mouse: point, now: Date(timeIntervalSinceReferenceDate: time))
            XCTAssertEqual(copy.alphaValue, 0, "t=\(time)")
            XCTAssertTrue(copy.ignoresMouseEvents)
        }
    }

    func testOnlyTheTouchingHalfWaitsOnAllThreeEdges() {
        for edge in [DockOrientation.bottom, .left, .right] {
            let horizontal = edge == .bottom
            let dx = horizontal ? -frame.width / 2 : (edge == .left ? -frame.width : frame.width)
            let neighbor = SampleScreen(11, frame.offsetBy(dx: dx, dy: horizontal ? -frame.height : -frame.height / 2))
            let window = copy(DockSettings(orientation: edge, autohide: true, revealDelay: .immediate),
                              neighbors: [neighbor])
            defer { window.close() }
            func hot(_ offset: CGFloat) -> NSPoint {
                horizontal ? NSPoint(x: frame.midX + offset, y: frame.minY + 1)
                    : NSPoint(x: edge == .left ? frame.minX + 1 : frame.maxX - 1, y: frame.midY + offset)
            }
            tick(window, hot(-1), 0)
            tick(window, hot(-40), 0.149)
            tick(window, hot(-2), 0.15, shown: true)
            let away = NSPoint(x: frame.midX, y: frame.midY)
            tick(window, away, 1, shown: true)
            tick(window, away, 1.151)
            tick(window, hot(-1), 2)
            tick(window, hot(0), 2.01, shown: true)
        }
    }

    func testGapOverlapAndCornerContactLeaveAnEdgeExposedButOnePointOfWidthCounts() {
        let placement = DockPlacement(screen: frame, visible: frame, edge: .bottom, coversNative: false)
        let point = NSPoint(x: frame.minX, y: frame.minY + 1)
        let below = frame.offsetBy(dx: 0, dy: -frame.height)
        for other in [below.offsetBy(dx: 0, dy: -1), below.offsetBy(dx: 0, dy: 1),
                      below.offsetBy(dx: -frame.width, dy: 0), frame] {
            let segment = placement.revealSegment(at: point, layout: [10: frame, 11: other])
            XCTAssertFalse(segment.shared)
            XCTAssertEqual(segment.span, frame.minX..<frame.maxX)
        }
        let sliver = below.offsetBy(dx: 1 - frame.width, dy: 0)
        let segment = placement.revealSegment(at: point, layout: [10: frame, 11: sliver])
        XCTAssertTrue(segment.shared)
        XCTAssertEqual(segment.span, frame.minX..<(frame.minX + 1))
    }

    func testLongerDelayWinsAndDisabledProtectionKeepsTheOriginalContinuousEdge() {
        let below = SampleScreen(11, frame.offsetBy(dx: -frame.width / 2, dy: -frame.height))
        let hot = NSPoint(x: frame.midX - 1, y: frame.minY + 1)
        for (delay, minimum, seconds) in [(DockRevealDelay.ms300, DockSeamDwell.ms150, 0.3),
                                          (.system, .ms300, 0.47), (.immediate, .ms300, 0.3),
                                          (.immediate, .ms100, 0.1)] {
            let settings = DockSettings(autohide: true, autohideDelay: 0.47, revealDelay: delay, seamDwell: minimum)
            let window = copy(settings, neighbors: [below])
            defer { window.close() }
            tick(window, hot, 0)
            tick(window, hot, seconds - 0.001)
            tick(window, hot, seconds, shown: true)
        }
        let original = copy(DockSettings(autohide: true, revealDelay: .ms300, seamDwell: nil), neighbors: [below])
        defer { original.close() }
        tick(original, NSPoint(x: frame.midX + 1, y: hot.y), 0)
        tick(original, hot, 0.299)
        tick(original, hot, 0.3, shown: true)
    }

    func testNeighborAndExposedSegmentsHaveSeparateClocksEvenWithEqualDelays() {
        let below = frame.offsetBy(dx: 0, dy: -frame.height)
        let left = NSPoint(x: frame.midX - 20, y: frame.minY + 1)
        let right = NSPoint(x: frame.midX + 20, y: left.y)
        let split = [SampleScreen(11, below.offsetBy(dx: -frame.width / 2, dy: 0)),
                     SampleScreen(12, below.offsetBy(dx: frame.width / 2, dy: 0))]
        let island = [SampleScreen(11, below.insetBy(dx: frame.width / 2 - 10, dy: 0))]
        for neighbors in [split, island, [split[1]]] {
            let window = copy(DockSettings(autohide: true, revealDelay: .ms300), neighbors: neighbors)
            defer { window.close() }
            tick(window, left, 0)
            tick(window, right, 0.2)
            tick(window, right, 0.499)
            tick(window, right, 0.5, shown: true)
        }
    }

    func testLeavingChangingLayoutLosingSourceAndFinalPointerRecheckCancelTheWait() {
        let below = frame.offsetBy(dx: 0, dy: -frame.height)
        let hot = NSPoint(x: frame.midX, y: frame.minY + 1)
        let across = NSPoint(x: hot.x, y: frame.minY - 1)
        let window = copy(DockSettings(autohide: true, revealDelay: .immediate), neighbors: [SampleScreen(11, below)])
        defer { window.close() }
        tick(window, hot, 0)
        tick(window, NSPoint(x: hot.x, y: frame.minY + 4), 0.1)
        tick(window, hot, 0.2)
        screens[1] = SampleScreen(11, below.offsetBy(dx: 10, dy: 0))
        tick(window, hot, 0.4)
        screens[1] = SampleScreen(12, screens[1].frame)
        tick(window, hot, 0.6)
        window.screenWillChange()
        tick(window, hot, 0.8)
        window.orderOut(nil)
        tick(window, hot, 1)
        tick(window, hot, 1.15, recheck: across)
        tick(window, hot, 1.4)
        let source = screens.removeFirst()
        tick(window, hot, 1.6)
        screens.append(source)
        tick(window, hot, 1.8)
        screens.reverse() // 顺序不是布局，不应令等待一直重新开始。
        tick(window, hot, 1.951, shown: true)
    }

    func testChangingSeamChoiceRestartsRevealButNotRetraction() {
        let below = SampleScreen(11, frame.offsetBy(dx: 0, dy: -frame.height))
        let hot = NSPoint(x: frame.midX, y: frame.minY + 1)
        let away = NSPoint(x: frame.midX, y: frame.midY)
        var settings = DockSettings(autohide: true, revealDelay: .immediate)
        let window = copy(settings, neighbors: [below])
        defer { window.close() }
        func change(_ dwell: DockSeamDwell?) {
            settings.seamDwell = dwell
            window.update(items: DockPreviewSample.items, settings: settings, on: screens[0],
                          style: DockStyle(reduceMotion: true), resizingIcons: true)
        }
        tick(window, hot, 0)
        change(.ms100)
        tick(window, hot, 0.12)
        tick(window, hot, 0.221, shown: true)
        tick(window, away, 1, shown: true)
        change(nil)
        tick(window, away, 1.151)
        tick(window, hot, 1.16, shown: true)
    }
}
