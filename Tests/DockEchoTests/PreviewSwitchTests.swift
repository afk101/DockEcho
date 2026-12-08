import AppKit
import XCTest
@testable import DockEcho

final class PreviewSwitchTests: XCTestCase {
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
