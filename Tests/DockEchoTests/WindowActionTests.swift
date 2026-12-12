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
}
