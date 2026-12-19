import AppKit
import XCTest
@testable import DockEcho

final class DockPanelOrderTests: XCTestCase {
    @MainActor func testRaisingBackdropCannotCoverIconsOrPreviews() {
        _ = NSApplication.shared
        let backdrop = DockCover()
        let copy = DockWindow()
        let preview = DockPopoverPanel(content: NSView())

        // Order-front requests can reorder peers even after the copy has appeared.
        XCTAssertGreaterThan(backdrop.level.rawValue, Int(CGWindowLevelForKey(.dockWindow)))
        XCTAssertGreaterThan(copy.level.rawValue, backdrop.level.rawValue)
        XCTAssertGreaterThan(preview.level.rawValue, copy.level.rawValue)
    }
}
