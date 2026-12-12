import AppKit
import XCTest
@testable import DockEcho

struct TransferSample {
    let source = MoveDisplay(id: 1, key: "source",
        frame: CGRect(x: -1920, y: -200, width: 1920, height: 1080),
        visible: CGRect(x: -1920, y: -172, width: 1920, height: 1000))
    let destination = MoveDisplay(id: 2, key: "destination",
        frame: CGRect(x: 0, y: 0, width: 900, height: 650),
        visible: CGRect(x: 0, y: 24, width: 900, height: 600))
    let before = CGRect(x: -1740, y: -140, width: 1200, height: 830)
    let after = CGRect(x: 0, y: 24, width: 900, height: 599)
    let target = MoveTarget(element: AXUIElementCreateApplication(151), pid: 151, windowID: 9)
    var displays: [MoveDisplay] { [destination, source] }
    var move: WindowTransfer { transfer(before, after)! }

    func transfer(_ start: CGRect, _ end: CGRect) -> WindowTransfer? {
        WindowTransfer(target: target, before: start, after: end, destination: destination, displays: displays)
    }
}

final class WindowTransferTests: XCTestCase {
    private let f = TransferSample()

    func testRejectsSameDisplayNoChangeOffScreenAndMissedDestination() {
        XCTAssertNil(f.transfer(f.after.offsetBy(dx: 1, dy: 0), f.after))
        XCTAssertNil(f.transfer(f.before, f.before))
        XCTAssertNil(f.transfer(f.before, f.before.offsetBy(dx: 1, dy: 0)))
        XCTAssertNil(f.transfer(f.before, CGRect(x: 1000, y: 0, width: 20, height: 20)))
        XCTAssertNil(f.transfer(f.before.offsetBy(dx: -3000, dy: 0), f.after))
        XCTAssertNil(f.transfer(f.before, .zero))
    }

    func testRequiresOriginalUsableAreaAndBothIdentitiesNotArrayIndex() {
        let move = f.move, source = f.source
        XCTAssertTrue(move.fits(f.displays.reversed()))
        XCTAssertFalse(move.fits([source]))
        XCTAssertFalse(move.fits([f.destination]))
        for bad in [
            MoveDisplay(id: 1, key: "replacement", frame: source.frame, visible: source.visible),
            MoveDisplay(id: 3, key: source.key, frame: source.frame, visible: source.visible),
            MoveDisplay(id: 1, key: source.key, frame: source.frame.offsetBy(dx: 4, dy: 0), visible: source.visible),
            MoveDisplay(id: 1, key: source.key, frame: source.frame, visible: source.visible.insetBy(dx: 0, dy: 100))
        ] {
            XCTAssertFalse(move.fits([f.destination, bad]))
            XCTAssertFalse(move.fits(f.displays + [bad]))
        }
    }

    func testClosedMovedResizedExpiredAndNoResizeCapabilityNeverWrite() {
        let move = f.move
        for frame in [nil, f.after.offsetBy(dx: 1, dy: 0), f.after.insetBy(dx: 0, dy: 1), f.after] {
            let access = MoveWindowAccess(read: { _ in frame }, canResize: { _ in true },
                position: { _, _ in XCTFail(); return false }, size: { _, _ in XCTFail(); return false })
            XCTAssertEqual(access.restore(move) { frame != move.after }, .invalid)
        }
        let locked = MoveWindowAccess(read: { _ in move.after }, canResize: { _ in false },
            position: { _, _ in XCTFail(); return false })
        XCTAssertEqual(locked.restore(move) { true }, .invalid)
    }

    func testReplacementOrReusedIDCannotSubstituteForExactElement() {
        // Inert local handles only. No attribute query or action is sent.
        let target = f.target, other = AXUIElementCreateApplication(-1)
        func forbidden() -> CGWindowID { XCTFail("No ID lookup for a missing element"); return target.windowID }
        XCTAssertFalse(target.isListed(in: [], currentID: forbidden()))
        XCTAssertFalse(target.isListed(in: [other], currentID: forbidden()))
        XCTAssertFalse(target.isListed(in: [target.element], currentID: target.windowID + 1))
        XCTAssertTrue(target.isListed(in: [other, target.element], currentID: target.windowID))
        let unknown = MoveTarget(element: target.element, pid: target.pid, windowID: 0)
        XCTAssertFalse(unknown.isListed(in: [other], currentID: forbidden()))
        XCTAssertTrue(unknown.isListed(in: [target.element], currentID: forbidden()))
    }

    func testWindowChangeDuringResizeCapabilityCheckAbortsBeforeNextWrite() {
        for changeOn in [1, 2] {
            var frame = f.after, checks = 0, writes = 0
            let access = MoveWindowAccess(read: { _ in frame }, canResize: { _ in
                checks += 1
                if checks == changeOn { frame.origin.x += 1 }
                return true
            }, position: { _, point in writes += 1; frame.origin = point; return true },
               size: { _, _ in XCTFail(); return false })
            XCTAssertEqual(access.restore(f.move) { true }, changeOn == 1 ? .invalid : .rejected)
            XCTAssertEqual(writes, changeOn - 1)
        }
    }

    func testRefusedOrClampedResizeIsNotSuccessEvenWhenSetterSucceeds() {
        for accepted in [true, false] {
            var frame = f.after
            let access = MoveWindowAccess(read: { _ in frame }, canResize: { _ in true },
                position: { _, point in frame.origin = point; return true }, size: { _, _ in accepted })
            XCTAssertEqual(access.restore(f.move) { true }, .rejected)
            XCTAssertNotEqual(frame, f.before)
        }
    }

    func testReadBackActualFrameAndRestoreOriginalNegativeCoordinatesAfterClamp() {
        var frame = f.after
        let move = f.move
        let access = MoveWindowAccess(read: { target in
            XCTAssertTrue(CFEqual(target.element, move.target.element))
            return frame
        }, canResize: { _ in true }, position: { _, value in frame.origin = value; return true },
           size: { _, value in frame.size = value; frame.origin.x += 1; return true })
        XCTAssertEqual(access.restore(move) { true }, .restored)
        XCTAssertEqual(frame, f.before)
    }

    func testFixedSizeMovedWithoutResizeOnlyRestoresPosition() {
        var frame = CGRect(origin: f.after.origin, size: CGSize(width: 240, height: 180))
        let before = CGRect(origin: f.before.origin, size: frame.size)
        let move = f.transfer(before, frame)!
        let access = MoveWindowAccess(read: { _ in frame }, canResize: { _ in false },
            position: { _, value in frame.origin = value; return true }, size: { _, _ in XCTFail(); return false })
        XCTAssertEqual(access.restore(move) { true }, .restored)
        XCTAssertEqual(frame, before)
    }
}
