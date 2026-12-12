import AppKit
import XCTest
@testable import DockEcho

final class OverlapSampleTests: XCTestCase {
    private let left = CGRect(x: -420, y: -120, width: 360, height: 64)
    private let right = CGRect(x: 4, y: -320, width: 64, height: 480)

    private func sample(_ rows: [[String: Any]]) -> DockWindowCounts {
        DockWindowCounts.counts(in: rows, owners: [1: "Notes", 2: "com.apple.dock", getpid(): "self"],
                                displays: [RunningSample.left, RunningSample.right], shelves: [10: left, 20: right])
    }

    func testEachShelfUsesPositiveAreaNotMajorityOrSharedBoundary() {
        XCTAssertEqual(sample([RunningSample.row(-260, y: -170)]).overlapping, [10, 20])
        XCTAssertEqual(sample([RunningSample.row(left.minX, y: left.minY - 240)]).overlapping, [])
        XCTAssertEqual(sample([RunningSample.row(left.minX, y: left.minY - 239.5)]).overlapping, [10])
        XCTAssertEqual(sample([RunningSample.row(right.maxX, y: -120)]).overlapping, [])
        XCTAssertEqual(sample([RunningSample.row(right.maxX - 1, y: -120)]).overlapping, [20])
        let regular = sample([RunningSample.row(-260, y: -170)])
        XCTAssertEqual(regular.all["Notes"], 1)
        XCTAssertEqual(regular.local["A"]?["Notes"], 1)
        var counts = DockWindowSample()
        XCTAssertTrue(counts.receive(regular))
        XCTAssertTrue(counts.latest?.overlapping.isEmpty == true)
        XCTAssertFalse(counts.receive(sample([RunningSample.row(-550, y: -170)])))
    }

    func testMissingMinimizedTinyTransparentSystemAndOwnWindowsAreNotHits() {
        let valid = RunningSample.row(-260, y: -170)
        var rows = [RunningSample.row(-260, y: -170, pid: 2),
                    RunningSample.row(-260, y: -170, pid: 7),
                    RunningSample.row(-260, y: -170, pid: Int(getpid())),
                    RunningSample.row(-260, y: -170, visible: false)]
        for (key, value): (CFString, Any?) in [
            (kCGWindowLayer, 3), (kCGWindowAlpha, 0), (kCGWindowIsOnscreen, nil),
            (kCGWindowBounds, nil), (kCGWindowBounds, CGRect(x: -100, y: -120, width: 110, height: 20).dictionaryRepresentation)
        ] {
            var row = valid
            row[key as String] = value
            rows.append(row)
        }
        XCTAssertTrue(sample(rows).overlapping.isEmpty)
        XCTAssertEqual(sample(rows + [valid]).overlapping, [10, 20])
        XCTAssertTrue(DockWindowCounts.counts(in: [valid], owners: [1: "Notes"]).overlapping.isEmpty)
    }

    func testJitterNeedsTwoSpacedObservationsInBothDirections() {
        var state = ShelfOverlap()
        func observe(_ hit: Bool?, _ t: TimeInterval) -> Bool {
            let time = Date(timeIntervalSinceReferenceDate: t)
            state.receive(hit, started: time, now: time)
            return state.confirmed
        }
        XCTAssertFalse(observe(true, 0))
        XCTAssertFalse(observe(false, 1))
        XCTAssertFalse(observe(true, 2))
        XCTAssertFalse(observe(true, 2.02))
        XCTAssertTrue(observe(true, 3))
        XCTAssertTrue(observe(false, 4))
        XCTAssertTrue(observe(true, 5))
        XCTAssertTrue(observe(false, 6))
        XCTAssertFalse(observe(false, 7))
        XCTAssertFalse(observe(true, 8))
        XCTAssertTrue(observe(true, 9))
        XCTAssertFalse(observe(nil, 10))
    }

    func testHungLateAndClockReversedSamplesDoNotReviveOrKeepOldState() {
        let now = Date()
        var state = ShelfOverlap()
        let later = now.addingTimeInterval(1)
        let deadline = later.addingTimeInterval(ShelfOverlapConstants.sampleLifetime)
        state.receive(true, started: now, now: now)
        state.receive(true, started: later, now: later)
        XCTAssertTrue(state.confirmed)
        state.expire(at: deadline)
        XCTAssertFalse(state.confirmed)
        state.receive(true, started: later, now: deadline)
        state.receive(true, started: deadline, now: deadline)
        XCTAssertFalse(state.confirmed)
        state.receive(true, started: deadline.addingTimeInterval(1), now: deadline.addingTimeInterval(1))
        XCTAssertTrue(state.confirmed)
        state.expire(at: now)
        XCTAssertFalse(state.confirmed)
    }
}
