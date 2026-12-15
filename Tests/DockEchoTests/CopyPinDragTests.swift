import AppKit
import XCTest
@testable import DockEcho

final class CopyPinDragTests: XCTestCase {
    func testEveryGapUsesTheDrawnFramesIncludingDividerOnAllEdges() throws {
        for edge in [DockOrientation.bottom, .left, .right] {
            for size: CGFloat in [16, 64] {
                let shelf = NSRect(x: 8, y: 12, width: 400, height: 400)
                let step = size + 2
                let starts = [0, step, step * 2, step * 3 + 12, step * 4 + 12, step * 5 + 12]
                let frames = starts.map { edge.strip(in: shelf, start: $0, length: size, distance: 4, thickness: size) }
                let area = edge.strip(in: shelf, start: 0, length: 400, distance: 0, thickness: size + 8)
                let track = PinDropTrack(tiles: frames[1...4], edge: edge, shelf: area, spacing: 2)
                func point(_ offset: CGFloat) -> NSPoint {
                    let band = edge.strip(in: area, start: offset, length: 0, distance: 0, thickness: size + 8)
                    return NSPoint(x: band.midX, y: band.midY)
                }
                XCTAssertNil(track.gap(at: point(size / 2)))
                XCTAssertNil(track.gap(at: point(starts[5])))
                XCTAssertNil(track.gap(at: NSPoint(x: -1, y: -1)))
                for slot in 1...4 {
                    let before = point(starts[slot] + size / 4)
                    let after = point(starts[slot] + 3 * size / 4)
                    XCTAssertEqual(track.gap(at: before), slot)
                    XCTAssertEqual(track.gap(at: after), slot + 1)
                    for gap in slot...slot + 1 {
                        let line = track.line(before: gap)
                        XCTAssertTrue(area.contains(line))
                        XCTAssertEqual(track.gap(at: NSPoint(x: line.midX, y: line.midY)), gap)
                    }
                }
                let middle = point(starts[3] - 7)
                XCTAssertTrue(track.line(before: 3).contains(middle))
                XCTAssertEqual(track.gap(at: middle), 3)
            }
        }
    }

    func testOnlyLastVisibleInsertionCanCommit() throws {
        let area = NSRect(x: 0, y: 0, width: 80, height: 24)
        let tiles = (0..<4).map { NSRect(x: $0 * 20 + 2, y: 4, width: 16, height: 16) }
        let track = PinDropTrack(tiles: tiles[...], edge: .bottom, shelf: area, spacing: 4)
        let start = NSPoint(x: 70, y: 12), beforeB = NSPoint(x: 22, y: 12)
        var drag = PinDrag(source: 3, start: start)
        XCTAssertNil(drag.release(at: beforeB, in: track))
        drag.update(NSPoint(x: 69, y: 12), in: track)
        XCTAssertNil(drag.gap)
        drag.update(beforeB, in: track)
        XCTAssertEqual(drag.gap, 1)
        XCTAssertEqual(drag.release(at: beforeB, in: track), 1)
        XCTAssertNil(drag.release(at: NSPoint(x: 52, y: 12), in: track))
        XCTAssertNil(drag.release(at: NSPoint(x: 22, y: 25), in: track))
        drag.update(start, in: track)
        XCTAssertNil(drag.gap)
        drag.update(NSPoint(x: 10, y: 35), in: track)
        drag.update(beforeB, in: track)
        XCTAssertNil(drag.release(at: beforeB, in: track), "离开后不重用旧手势")
    }
}
