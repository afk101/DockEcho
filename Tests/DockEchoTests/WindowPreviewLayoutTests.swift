import AppKit
import XCTest
@testable import DockEcho

final class WindowPreviewLayoutTests: XCTestCase {
    func testAsymmetricDisplaysEdgesAndDenseGroups() throws {
        for screen in [NSRect(x: -1280, y: 180, width: 1280, height: 742),
                       NSRect(x: 20, y: -420, width: 320, height: 220),
                       NSRect(x: 1500, y: 0, width: 2560, height: 1440)] {
            for side in [DockOrientation.bottom, .left, .right] {
                for end in [false, true] {
                    let x = (side == .right || (side == .bottom && end)) ? screen.maxX - 48 : screen.minX
                    let anchor = NSRect(x: x, y: end && side != .bottom ? screen.maxY - 48 : screen.minY,
                                        width: 48, height: 48)
                    let p = try XCTUnwrap(PreviewPlacement(visible: screen, anchor: anchor, orientation: side))
                    for mode in PreviewMode.allCases {
                        for size in PreviewSize.allCases {
                            let plan = WindowPreviewLayout(counts: [1, 37, 2], available: p.region.size, mode: mode, size: size)
                            let frame = p.frame(for: plan.panelSize)
                            XCTAssertTrue(screen.contains(frame) && p.region.contains(frame), "\(frame) in \(p.region)")
                            XCTAssertFalse(anchor.intersects(frame))
                            XCTAssertEqual(plan.isList, mode != .thumbnails)
                            XCTAssertEqual(plan.tiles.count, 40)
                            XCTAssertEqual(plan.separators.count, 2)
                            let doc = NSRect(origin: .zero, size: plan.documentSize)
                            XCTAssertTrue(plan.tiles.allSatisfy { doc.contains($0) && $0.height <= plan.scrollFrame.height })
                            XCTAssertEqual(plan.tiles.last?.maxY, doc.maxY)
                        }
                    }
                }
            }
        }
    }

    func testAutoFollowsAvailableHeightAndManualSize() {
        func plan(_ height: CGFloat, _ size: PreviewSize, _ mode: PreviewMode = .automatic) -> WindowPreviewLayout {
            WindowPreviewLayout(counts: [2, 1], available: NSSize(width: 800, height: height), mode: mode, size: size)
        }
        XCTAssertFalse(plan(500, .medium).isList)
        XCTAssertTrue(plan(280, .medium).isList)
        XCTAssertFalse(plan(280, .medium, .thumbnails).isList)
        XCTAssertTrue(plan(500, .medium, .list).isList)
        XCTAssertEqual(plan(500, .small).tiles.first?.width, 160)
        XCTAssertEqual(plan(700, .large).tiles.first?.width, 300)
        XCTAssertNil(PreviewPlacement(visible: NSRect(x: 0, y: 0, width: 180, height: 80),
                                     anchor: .zero, orientation: .bottom))
    }
}
