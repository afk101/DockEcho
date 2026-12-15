import AppKit
import XCTest
@testable import DockEcho

final class PreviewSwitchTests: XCTestCase {
    @MainActor func testCoveredDockCannotReplaceOrDismissTheCopyPreviewOnExit() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let fixture = ShortcutFixture()
        defer { fixture.cleanUp() }
        let dock = SampleDock(id: ScreenGeometry.displayID(screen))
        var copy: DockWindow?
        let host = DockController(realDock: dock, defaults: fixture.defaults, cover: dock) { copy = $0 }
        host.connectedScreens = { [screen] }
        fixture.defaults.set(true, forKey: GeneralPreference.includePrimaryScreen.key)
        host.applyDockSnapshot(DockSettings(), items: [DockPreviewSample.front])
        var events = [String]()
        host.onDismissPreviews = { events.append("dismiss") }
        host.onHover = { hover in
            switch hover {
            case .app(let t): events.append(t.bundleID)
            case .away: events.append("away")
            case .other: events.append("other")
            case .folder: XCTFail()
            }
        }
        let anchor = NSRect(x: screen.frame.midX, y: screen.frame.minY, width: 48, height: 73)
        let app = HoverTarget(bundleID: "copy", anchor: anchor, screen: screen, orientation: .bottom)
        let native = HoverTarget(bundleID: "underneath", anchor: anchor, screen: screen, orientation: .bottom)
        host.routeHover(.app(native))
        XCTAssertEqual(events, ["underneath"], "The setting alone does not cover the Dock")
        dock.ready(true)
        XCTAssertEqual(events, ["underneath", "dismiss"], "Retire pending native work when the cover appears")
        events.removeAll()
        let window = try XCTUnwrap(copy)
        host.routeHover(.app(native))
        window.onHover?(.app(app))
        window.onHover?(.away)
        // AX can repeat the same selection or report a neighbor as the pointer enters the gap.
        host.routeHover(.app(app))
        host.routeHover(.app(native))
        host.routeHover(.other)
        host.routeHover(.away)
        XCTAssertEqual(events, ["copy", "away"])
        dock.ready(false)
        host.routeHover(.app(native))
        XCTAssertEqual(events, ["copy", "away", "dismiss", "underneath"])
    }

    @MainActor func testCoveredCopyTracksMovementWhenTheBackdropGetsTheMouseEvents() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let fixture = ShortcutFixture()
        defer { fixture.cleanUp() }
        let copy = DockWindow(defaults: fixture.defaults)
        defer { copy.close() }
        let items = [DockPreviewSample.front, DockPreviewSample.messages]
        copy.update(items: items, settings: DockSettings(), on: screen, centerTiles: true)
        let icons = try XCTUnwrap((copy.contentView as? DockRootView)?.icons)
        var events = [String]()
        copy.onHover = { hover in
            if case .app(let t) = hover { events.append(t.bundleID) }
            if case .away = hover { events.append("away") }
        }
        let outside = NSPoint(x: screen.frame.midX, y: screen.frame.midY)
        copy.pointerTick(mouse: outside)
        for index in items.indices {
            let frame = try XCTUnwrap(icons.visibleAppFrame(at: index))
            let point = NSPoint(x: frame.midX, y: frame.midY)
            copy.pointerTick(mouse: point)
            copy.pointerTick(mouse: point)
        }
        copy.pointerTick(mouse: outside)
        XCTAssertEqual(events, items.map(\.id) + ["away"])
        let first = try XCTUnwrap(icons.visibleAppFrame(at: 0))
        let point = NSPoint(x: first.midX, y: first.midY)
        copy.pointerTick(mouse: point)
        copy.resetHover()
        events.removeAll()
        copy.pointerTick(mouse: point)
        XCTAssertTrue(events.isEmpty, "A stationary pointer cannot revive a cleared preview")
    }

    func testProjectedMovementUsesTheActualPanelInEveryDockOrientation() {
        let panel = NSRect(x: -250, y: 50, width: 450, height: 210)
        // Approaches from bottom, left, and right, including an entry through the short edge.
        for (x, y, dx, dy) in [(0, 10, 7, 3), (-290, 120, 4, 8), (245, 180, -4, -6)] {
            let start = NSPoint(x: x, y: y)
            XCTAssertTrue(PreviewController.headsToward(panel, from: start,
                                                        through: NSPoint(x: x + dx, y: y + dy)))
        }
        // An intentional slide along the Dock, motion away, or an angle missing the panel.
        for (dx, dy) in [(4, 0), (2, -3), (20, 1)] {
            XCTAssertFalse(PreviewController.headsToward(panel, from: NSPoint(x: 0, y: 10),
                                                         through: NSPoint(x: dx, y: 10 + dy)))
        }
    }
}
