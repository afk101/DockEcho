import AppKit
import XCTest
@testable import DockEcho

final class WindowPairAreaTests: XCTestCase {
    private let display = MoveDisplay(id: 2, key: "left",
        frame: CGRect(x: -1501, y: -300, width: 1501, height: 1000),
        visible: CGRect(x: -1501, y: -275, width: 1501, height: 930))

    private func copy(_ side: DockOrientation, inset: CGFloat = 77.4) -> DockReservation {
        DockReservation(screenFrame: ScreenGeometry.cocoa(fromQuartz: display.frame, primaryHeight: 1080),
                        visibleFrame: ScreenGeometry.cocoa(fromQuartz: display.visible, primaryHeight: 1080),
                        orientation: side, inset: inset)
    }

    private func area(_ copies: [DockReservation]) -> WindowPairArea? {
        WindowPairArea(display: display, reservations: copies, primaryHeight: 1080)
    }

    func testNegativeAndOddScreenRespectsShelfOnEachEdgeWithoutDoubleSubtraction() throws {
        let plain = try XCTUnwrap(area([]))
        XCTAssertEqual(plain.half(.left), CGRect(x: -1501, y: -275, width: 750, height: 929))
        XCTAssertEqual(plain.half(.right), CGRect(x: -751, y: -275, width: 751, height: 929))
        XCTAssertEqual(plain.half(.top), CGRect(x: -1501, y: -275, width: 1501, height: 464))
        XCTAssertEqual(plain.half(.bottom), CGRect(x: -1501, y: 189, width: 1501, height: 465))
        XCTAssertEqual(area([copy(.bottom, inset: 30)]), plain)
        XCTAssertEqual(area([copy(.left)])?.usable, CGRect(x: -1423, y: -275, width: 1423, height: 929))
        XCTAssertEqual(area([copy(.right)])?.usable, CGRect(x: -1501, y: -275, width: 1423, height: 929))
        XCTAssertEqual(area([copy(.bottom)])?.usable, CGRect(x: -1501, y: -275, width: 1501, height: 897))
        let other = DockReservation(screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 1080),
            visibleFrame: .zero, orientation: .left, inset: 200)
        XCTAssertEqual(area([other]), plain)
        for edge in [DockOrientation.left, .right, .bottom] {
            let area = try XCTUnwrap(area([other, copy(edge)]))
            XCTAssertEqual(area.half(.left).union(area.half(.right)), area.usable)
            XCTAssertEqual(area.half(.left).maxX, area.half(.right).minX)
            XCTAssertFalse(area.half(.left).intersects(area.half(.right)))
            XCTAssertEqual(area.half(.top).union(area.half(.bottom)), area.usable)
            XCTAssertEqual(area.half(.top).maxY, area.half(.bottom).minY)
            XCTAssertFalse(area.half(.top).intersects(area.half(.bottom)))
        }
    }

    func testTwoThirdsUsesTheReservedAreaOnceOnEachEdge() throws {
        for edge in [DockOrientation.left, .right, .bottom] {
            let layout = try XCTUnwrap(area([copy(edge)]))
            let usable = layout.usable
            for side in PairSide.allCases {
                let frames = try XCTUnwrap(layout.split(selected: side, ratio: .currentTwoThirds))
                XCTAssertEqual(frames.current.union(frames.selected), usable)
                XCTAssertFalse(frames.current.intersects(frames.selected))
                switch side {
                case .left, .right: XCTAssertEqual(frames.current.width, edge == .bottom ? 1000 : 948)
                case .top, .bottom: XCTAssertEqual(frames.current.height, edge == .bottom ? 598 : 619)
                }
                let halves = try XCTUnwrap(layout.split(selected: side, ratio: .halves))
                XCTAssertEqual(halves.selected, layout.half(side))
                XCTAssertEqual(halves.current, layout.half(side.opposite))
            }
        }
    }

    func testOnlyTheCurrentLengthRoundsDownNotTheOriginOrRemainder() throws {
        let frame = CGRect(x: -1571.5, y: -300.25, width: 1502.25, height: 1503)
        let screen = MoveDisplay(id: 7, key: "fractional", frame: frame, visible: frame)
        let layout = try XCTUnwrap(WindowPairArea(display: screen, reservations: [], primaryHeight: 1080))
        let left = try XCTUnwrap(layout.split(selected: .left, ratio: .currentTwoThirds))
        XCTAssertEqual(left.selected, CGRect(x: -1571.5, y: -300.25, width: 501.25, height: 1502))
        XCTAssertEqual(left.current, CGRect(x: -1070.25, y: -300.25, width: 1001, height: 1502))
        let top = try XCTUnwrap(layout.split(selected: .top, ratio: .currentTwoThirds))
        XCTAssertEqual(top.selected, CGRect(x: -1571.5, y: -300.25, width: 1502.25, height: 501))
        XCTAssertEqual(top.current, CGRect(x: -1571.5, y: 200.75, width: 1502.25, height: 1001))
        let narrow = try XCTUnwrap(area([copy(.left, inset: 1499)]))
        XCTAssertNil(narrow.split(selected: .right, ratio: .currentTwoThirds))
        XCTAssertNotNil(narrow.split(selected: .right, ratio: .halves))
    }

    func testAppKitHeightCeilingAppliesEquallyToBothSides() throws {
        let sample = MoveDisplay(id: 1, key: "single", frame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
                                 visible: CGRect(x: 0, y: 30, width: 1920, height: 976))
        let area = try XCTUnwrap(WindowPairArea(display: sample, reservations: [], primaryHeight: 1080))
        XCTAssertEqual(area.half(.left), CGRect(x: 0, y: 30, width: 960, height: 975))
        XCTAssertEqual(area.half(.right), CGRect(x: 960, y: 30, width: 960, height: 975))
    }

    func testAmbiguousInvalidOrEmptyReservationIsRejected() {
        for inset in [CGFloat.nan, -CGFloat.infinity, -1, 1500, 1800] {
            XCTAssertNil(area([copy(.left, inset: inset)]))
        }
        XCTAssertNil(area([copy(.right), copy(.left)]))
        XCTAssertNil(area([copy(.bottom, inset: 975)]))
    }

    func testIntermediateFramesStayOnScreenForBothPlacementAndRecovery() throws {
        let layout = try XCTUnwrap(area([copy(.right)]))
        let samples = [CGRect(x: -1480, y: 90, width: 1200, height: 460),
                       CGRect(x: -380, y: 150, width: 340, height: 380),
                       display.frame] + PairSide.allCases.map(layout.half)
        for old in samples {
            for new in samples {
                var current = old
                let steps = layout.steps(from: old, to: new)
                XCTAssertLessThanOrEqual(steps.count, 3)
                for step in steps {
                    XCTAssertTrue(display.frame.contains(step))
                    XCTAssertNotEqual(current.origin == step.origin, current.size == step.size)
                    current = step
                }
                XCTAssertEqual(current, new)
            }
        }
    }
}
