import AppKit
import XCTest
@testable import DockEcho

final class WindowActionTests: XCTestCase {
    func testHalvesCoverVisibleFrameOnOffsetDisplayWithoutGapOrOverlap() {
        let visible = NSRect(x: -1535, y: 420, width: 1535, height: 908)
        XCTAssertEqual(WindowLayout.left.frame(in: visible), NSRect(x: -1535, y: 420, width: 767, height: 908))
        XCTAssertEqual(WindowLayout.right.frame(in: visible), NSRect(x: -768, y: 420, width: 768, height: 908))
        XCTAssertEqual(WindowLayout.maximize.frame(in: visible), visible)
    }

    func testMovingToSmallerOffsetDisplayPreservesRelativeCenterAndFitsOversizedWindow() {
        let source = NSRect(x: 0, y: 56, width: 1920, height: 1000)
        let destination = NSRect(x: -1200, y: -60, width: 1200, height: 760)
        let window = NSRect(x: 1240, y: 406, width: 400, height: 300)
        XCTAssertEqual(WindowLayout.movedFrame(window, from: source, to: destination),
                       NSRect(x: -500, y: 170, width: 400, height: 300))
        XCTAssertEqual(WindowLayout.movedFrame(source, from: source, to: destination), destination)
    }
}
