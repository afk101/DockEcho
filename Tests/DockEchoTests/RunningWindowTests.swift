import AppKit
import XCTest
@testable import DockEcho

/// Synthetic WindowServer dictionaries; the fixtures never query other applications.
enum RunningSample {
    static let left = screen(99, "A", x: -1000)
    static let right = screen(11, "B", x: 0)

    static func screen(_ id: CGDirectDisplayID, _ key: String, x: CGFloat, y: CGFloat = 0) -> MoveDisplay {
        let frame = CGRect(x: x, y: y, width: 1000, height: 800)
        return MoveDisplay(id: id, key: key, frame: frame, visible: frame)
    }

    static func row(_ x: CGFloat, y: CGFloat = 80, pid: Int = 1, visible: Bool = true) -> [String: Any] {
        [kCGWindowOwnerPID as String: pid, kCGWindowLayer as String: 0, kCGWindowAlpha as String: 1,
         kCGWindowIsOnscreen as String: visible,
         kCGWindowBounds as String: CGRect(x: x, y: y, width: 300, height: 240).dictionaryRepresentation]
    }

    static func read(_ rows: [[String: Any]], displays: [MoveDisplay] = [left, right]) -> DockWindowCounts {
        DockWindowCounts.counts(in: rows, owners: [1: "Notes", 2: "Messages", 3: "Notes"], displays: displays)
    }
}

final class RunningWindowTests: XCTestCase {
    private typealias Sample = RunningSample

    func testLargestPositiveOverlapStableTieAndClonedDesktop() {
        let left = Sample.left, right = Sample.right
        let rows = [Sample.row(-151), Sample.row(-149), Sample.row(-150), Sample.row(-150, pid: 2)]
        let normal = Sample.read(rows)
        XCTAssertEqual(normal.local[left.key], ["Notes": 2, "Messages": 1])
        XCTAssertEqual(normal.local[right.key], ["Notes": 1])
        XCTAssertEqual(normal, Sample.read(rows, displays: [right, left]))
        let clone = Sample.screen(24, "C", x: -1000)
        let mirrored = Sample.read(rows, displays: [right, clone, left])
        XCTAssertEqual(mirrored.local[clone.key], normal.local[left.key])
        XCTAssertEqual(mirrored.local[right.key], normal.local[right.key])
        XCTAssertEqual(mirrored.all, ["Notes": 3, "Messages": 1])
    }

    func testRecycledIDAndDuplicateIdentityDoNotInheritLocalMembership() {
        let original = Sample.read([Sample.row(-600)])
        let replacement = Sample.screen(Sample.left.id, "replacement", x: -1000)
        XCTAssertNil(original.local[replacement.key])
        let ambiguous = Sample.read([Sample.row(-600)], displays: [Sample.left, Sample.left])
        XCTAssertTrue(ambiguous.local.isEmpty)
        XCTAssertEqual(ambiguous.all, ["Notes": 1])
    }

    func testVerticalStackMinimizedAndUnknownAreNotInventedLocalCounts() {
        let upper = Sample.screen(44, "U", x: 0, y: -800)
        var missing = Sample.row(0, pid: 2)
        missing.removeValue(forKey: kCGWindowBounds as String)
        let rows = [Sample.row(0, y: -121), Sample.row(0, y: -119, pid: 3), Sample.row(0, pid: 2, visible: false),
                    Sample.row(1000), missing]
        let counts = Sample.read(rows, displays: [upper, Sample.right])
        XCTAssertEqual(counts.all, ["Notes": 3])
        XCTAssertEqual(counts.local[upper.key], ["Notes": 1])
        XCTAssertEqual(counts.local[Sample.right.key], ["Notes": 1])
        XCTAssertNil(counts.local[Sample.left.key])
        XCTAssertEqual(counts.unplaced, ["Notes", "Messages"])
    }

    func testAColdOrMixedGapCannotHideAllRunningItemsOrFreezeOldCounts() {
        let empty = Sample.read([])
        let full = Sample.read([Sample.row(-600)])
        var state = DockWindowSample()
        XCTAssertFalse(state.receive(empty))
        XCTAssertNil(state.latest)
        XCTAssertTrue(state.receive(full))
        XCTAssertFalse(state.receive(nil))
        XCTAssertTrue(state.receive(empty))
        XCTAssertNil(state.latest)
        XCTAssertFalse(state.receive(empty))
        XCTAssertTrue(state.receive(empty))
        XCTAssertEqual(state.latest, empty)
    }

    func testOneTransientGapKeepsLastSampleButRealMinimizationAndFailureConverge() {
        let full = Sample.read([Sample.row(-600)])
        let empty = Sample.read([Sample.row(-600, visible: false)])
        var state = DockWindowSample()
        XCTAssertFalse(state.receive(nil))
        XCTAssertTrue(state.receive(full))
        XCTAssertFalse(state.receive(nil))
        XCTAssertFalse(state.receive(full))
        XCTAssertFalse(state.receive(empty))
        XCTAssertEqual(state.latest, full)
        XCTAssertFalse(state.receive(full))
        XCTAssertFalse(state.receive(empty))
        XCTAssertTrue(state.receive(empty))
        XCTAssertEqual(state.latest, empty)
        XCTAssertTrue(state.receive(full))
        XCTAssertFalse(state.receive(nil))
        XCTAssertEqual(state.latest, full)
        XCTAssertTrue(state.receive(nil))
        XCTAssertNil(state.latest)
        XCTAssertTrue(state.receive(full))
    }
}
