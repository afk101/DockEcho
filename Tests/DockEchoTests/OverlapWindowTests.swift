import AppKit
import XCTest
@testable import DockEcho

/// Real DockWindow, shelf, event handlers and private pasteboard. No window is ordered on screen.
@MainActor
final class OverlapWindowTests: XCTestCase {
    private let note = DockItem(id: "com.apple.Notes", url: URL(fileURLWithPath: "/System/Applications/Notes.app"),
                                name: "备忘录", isRunning: true, kind: .app)
    private let reduced = DockStyle(reduceMotion: true)

    private func withWindow(_ run: (DockWindow, NSScreen, DockRootView) throws -> Void) throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let copy = DockWindow(defaults: defaults)
        defer { copy.close(); defaults.removePersistentDomain(forName: suite) }
        try run(copy, screen, XCTUnwrap(copy.contentView as? DockRootView))
        XCTAssertFalse(copy.isVisible)
    }

    func testActualBodyOnThreeEdgesAndTemporaryRevealWithoutReservation() throws {
        try withWindow { copy, screen, root in
            let frame = screen.frame
            let away = NSPoint(x: frame.midX, y: frame.midY)
            let now = Date()
            for edge in [DockOrientation.bottom, .left, .right] {
                let settings = DockSettings(tileSize: 48, magnification: true, orientation: edge,
                                            autohide: true, autohideDelay: 30)
                copy.update(items: [note], settings: settings, on: screen, style: reduced, hideOnOverlap: true)
                XCTAssertEqual(copy.alphaValue, 1)
                XCTAssertFalse(root.icons.metrics.settings.magnification)
                XCTAssertNil(copy.reservation)
                let shelf = try XCTUnwrap(copy.overlapShelf)
                let view = try XCTUnwrap(root.subviews.compactMap { $0 as? NSVisualEffectView }.first)
                let drawn = copy.convertToScreen(view.convert(view.bounds, to: nil))
                XCTAssertEqual(shelf, ScreenGeometry.quartz(fromCocoa: drawn))
                let panel = ScreenGeometry.quartz(fromCocoa: copy.frame)
                let hot: NSPoint, tangent: CGRect
                switch edge {
                case .bottom:
                    XCTAssertEqual(drawn.minY, frame.minY + 4, accuracy: 1)
                    hot = NSPoint(x: frame.midX, y: frame.minY + 1)
                    tangent = CGRect(x: shelf.midX, y: shelf.minY - 100, width: 200, height: 100)
                case .left:
                    XCTAssertEqual(drawn.minX, frame.minX + 4, accuracy: 1)
                    hot = NSPoint(x: frame.minX + 1, y: frame.midY)
                    tangent = CGRect(x: shelf.maxX, y: shelf.midY, width: 200, height: 100)
                case .right:
                    XCTAssertEqual(drawn.maxX, frame.maxX - 4, accuracy: 1)
                    hot = NSPoint(x: frame.maxX - 1, y: frame.midY)
                    tangent = CGRect(x: shelf.minX - 200, y: shelf.midY, width: 200, height: 100)
                }
                @MainActor func send(_ rect: CGRect, _ t: TimeInterval) {
                    var row = RunningSample.row(0)
                    row[kCGWindowBounds as String] = rect.dictionaryRepresentation
                    let counts = DockWindowCounts.counts(in: [row], owners: [1: "Other"],
                                                         shelves: [copy.displayID: shelf])
                    let time = now.addingTimeInterval(t)
                    copy.receiveOverlap(counts.overlapping.contains(copy.displayID), for: shelf, started: time, now: time)
                }
                @MainActor func tick(_ t: TimeInterval, _ mouse: NSPoint) {
                    copy.autohideTick(mouse: mouse, now: now.addingTimeInterval(t))
                }
                XCTAssertFalse(tangent.intersection(panel).isEmpty) // Transparent label / bounce room.
                send(tangent, 0)
                send(tangent, 1)
                tick(1, away)
                tick(1.3, away)
                XCTAssertEqual(copy.alphaValue, 1)
                let covered = shelf.insetBy(dx: -10, dy: -10)
                send(covered, 2)
                tick(2, away)
                tick(2.3, away)
                XCTAssertEqual(copy.alphaValue, 1)
                send(covered, 3)
                tick(3, away)
                tick(3.2, away)
                XCTAssertEqual(copy.alphaValue, 0)
                XCTAssertTrue(copy.ignoresMouseEvents)
                tick(3.3, away)
                XCTAssertEqual(copy.alphaValue, 0)
                tick(3.4, hot)
                XCTAssertEqual(copy.alphaValue, 1)
                copy.pointerTick(mouse: NSPoint(x: drawn.midX, y: drawn.midY))
                XCTAssertFalse(copy.ignoresMouseEvents)
                tick(3.6, away)
                tick(3.7, hot)
                tick(3.9, away)
                XCTAssertEqual(copy.alphaValue, 1)
                tick(4.1, away)
                XCTAssertEqual(copy.alphaValue, 0)
                send(tangent, 4.2)
                XCTAssertEqual(copy.alphaValue, 0)
                send(tangent, 5.2)
                XCTAssertEqual(copy.alphaValue, 1)
                XCTAssertNil(copy.reservation)
                XCTAssertEqual(copy.frame, ScreenGeometry.cocoa(fromQuartz: panel))
            }
        }
    }

    func testTrackingOwnContextMenuAndFileDropHoldTheShelfUntilDeparture() throws {
        try withWindow { copy, screen, root in
            copy.update(items: [note], settings: DockSettings(), on: screen, style: reduced, hideOnOverlap: true)
            let shelf = try XCTUnwrap(copy.overlapShelf)
            let start = Date()
            @MainActor func tick(_ t: TimeInterval) {
                let now = start.addingTimeInterval(t)
                copy.receiveOverlap(true, for: shelf, started: now, now: now)
                copy.autohideTick(mouse: NSPoint(x: screen.frame.midX, y: screen.frame.midY), now: now)
            }
            let icons = root.icons
            let point = icons.convert(NSPoint(x: icons.bounds.midX, y: icons.metrics.base / 2), to: nil)
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [],
                timestamp: 0, windowNumber: copy.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
            let menu = try XCTUnwrap(icons.menu(for: event))
            let delegate = try XCTUnwrap(menu.delegate)
            delegate.menuWillOpen?(menu)
            tick(0); tick(1); tick(2)
            XCTAssertEqual(copy.alphaValue, 1)
            delegate.menuDidClose?(menu)
            tick(3)
            let drag = FileDrag()
            defer { drag.draggingPasteboard.releaseGlobally() }
            drag.draggingDestinationWindow = copy
            drag.draggingLocation = point
            XCTAssertTrue(drag.draggingPasteboard.writeObjects([FileManager.default.temporaryDirectory as NSURL]))
            icons.defaults.set(true, forKey: FileTrayConstants.openWithDropKey)
            icons.openDroppedFiles = { _, _ in XCTFail("Only a hover, never deliver a file") }
            XCTAssertEqual(icons.draggingEntered(drag), .copy)
            tick(4); tick(5)
            XCTAssertEqual(copy.alphaValue, 1)
            icons.draggingExited(drag)
            tick(6)
            XCTAssertEqual(copy.alphaValue, 1)
            tick(6.2)
            XCTAssertEqual(copy.alphaValue, 0)
            copy.autohideTick(mouse: .zero, now: start.addingTimeInterval(9))
            XCTAssertEqual(copy.alphaValue, 1) // A stalled read cannot strand this hidden copy.
        }
    }

    func testResizingRejectsOldBodyAndDisablingRestoresOrdinaryMode() throws {
        try withWindow { copy, screen, _ in
            var settings = DockSettings(tileSize: 40)
            let away = NSPoint(x: screen.frame.midX, y: screen.frame.midY)
            @MainActor func layout(_ enabled: Bool) {
                copy.update(items: [note], settings: settings, on: screen, style: reduced, hideOnOverlap: enabled)
            }
            @MainActor func cover(_ rect: CGRect) {
                let now = Date()
                for t in [0.0, 1, 1.3] {
                    let time = now.addingTimeInterval(t)
                    copy.receiveOverlap(true, for: rect, started: time, now: time)
                    copy.autohideTick(mouse: away, now: time)
                }
            }
            layout(false)
            XCTAssertNotNil(copy.reservation)
            layout(true)
            let old = try XCTUnwrap(copy.overlapShelf)
            cover(old)
            XCTAssertEqual(copy.alphaValue, 0)
            layout(true)
            XCTAssertEqual(copy.alphaValue, 0)
            settings.tileSize = 56
            layout(true)
            let next = try XCTUnwrap(copy.overlapShelf)
            XCTAssertNotEqual(next, old)
            cover(old)
            XCTAssertEqual(copy.alphaValue, 1)
            cover(next)
            XCTAssertEqual(copy.alphaValue, 0)
            copy.receiveOverlap(nil, for: next, started: Date(), now: Date())
            XCTAssertEqual(copy.alphaValue, 1)
            settings.autohide = true
            layout(false)
            XCTAssertNil(copy.overlapShelf)
            XCTAssertEqual(copy.alphaValue, 0)
            XCTAssertNil(copy.reservation)
            settings.autohide = false
            layout(false)
            XCTAssertEqual(copy.alphaValue, 1)
            XCTAssertEqual(try XCTUnwrap(copy.reservation).inset, 4 + 56 * 1.42, accuracy: 0.01)
        }
    }
}
