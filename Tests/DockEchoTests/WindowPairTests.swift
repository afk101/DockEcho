import AppKit
import XCTest
@testable import DockEcho

final class PairFixture {
    let screen = MoveDisplay(id: 1, key: "screen",
        frame: CGRect(x: 0, y: 0, width: 1201, height: 800),
        visible: CGRect(x: 0, y: 20, width: 1201, height: 720))
    let original = [CGRect(x: 100, y: 30, width: 300, height: 220),
                    CGRect(x: 600, y: 200, width: 500, height: 420),
                    CGRect(x: 140, y: 500, width: 560, height: 230)]
    let members: [PairWindow] = (0..<3).map { index in
        let pid = pid_t(4810 + index)
        let owner = WindowSearchApp(pid: pid, bundleID: "sample.\(index)", name: "同名")
        let element = AXUIElementCreateApplication(-pid)
        return PairWindow(owner: owner, target: MoveTarget(element: element, pid: pid, windowID: UInt32(index + 1)))
    }
    lazy var area = WindowPairArea(display: screen, reservations: [], primaryHeight: 800)!
    lazy var frames = original
    var writes = [Int]()
    var focus = 1
    var refused = Set<Int>()
    var afterWrite: ((Int) -> Void)?
    var access = WindowPairAccess()

    init() {
        access.current = { _ in true }
        access.standard = { _ in true }
        access.onDesktop = { _ in true }
        access.focused = { [unowned self] _ in self.members[self.focus].target.element }
        access.windows.read = { [unowned self] in self.frames[self.index($0.element)] }
        access.windows.canResize = { _ in true }
        access.windows.position = { [unowned self] el, origin in self.write(el) { $0.origin = origin } }
        access.windows.size = { [unowned self] el, size in self.write(el) { $0.size = size } }
    }

    private func index(_ el: AXUIElement) -> Int {
        members.firstIndex { CFEqual($0.target.element, el) }!
    }

    private func write(_ el: AXUIElement, change: (inout CGRect) -> Void) -> Bool {
        let id = index(el)
        writes.append(id)
        guard !refused.contains(writes.count) else { return false }
        change(&frames[id])
        afterWrite?(writes.count)
        return true
    }

    func propose(_ side: PairSide = .left, ratio: PairRatio = .halves, as selected: PairWindow? = nil) -> WindowPair? {
        WindowPair(selected: selected ?? members[0], current: members[1], side: side, ratio: ratio,
                   area: area, access: access)
    }
}

final class WindowPairTests: XCTestCase {
    func testCurrentGetsWholePointsAndSelectedGetsTheExactRemainderOnAnySide() throws {
        let f = PairFixture()
        let display = MoveDisplay(id: 1, key: "square", frame: CGRect(x: 0, y: 0, width: 1501, height: 1600),
                                  visible: CGRect(x: 0, y: 20, width: 1501, height: 1502))
        f.area = try XCTUnwrap(WindowPairArea(display: display, reservations: [], primaryHeight: 1600))
        for side in PairSide.allCases {
            let pair = try XCTUnwrap(f.propose(side, ratio: .currentTwoThirds))
            XCTAssertEqual(pair.apply(using: f.access) { true }, .placed)
            let selected = f.frames[0], current = f.frames[1]
            let axis: KeyPath<CGRect, CGFloat> = side == .left || side == .right ? \.width : \.height
            XCTAssertEqual(current[keyPath: axis], 1000, side.rawValue)
            XCTAssertEqual(selected[keyPath: axis], 501, side.rawValue)
            XCTAssertEqual(selected.union(current), CGRect(x: 0, y: 20, width: 1501, height: 1501))
            XCTAssertFalse(selected.intersects(current))
            XCTAssertEqual(f.frames[2], f.original[2])
            switch side {
            case .left: XCTAssertEqual(selected.maxX, current.minX)
            case .right: XCTAssertEqual(selected.minX, current.maxX)
            case .top: XCTAssertEqual(selected.maxY, current.minY)
            case .bottom: XCTAssertEqual(selected.minY, current.maxY)
            }
        }
    }

    func testTwoSpecificWindowsSwapSidesAndLeavePeerUnchanged() throws {
        let f = PairFixture()
        for (side, peer) in [(PairSide.left, PairSide.right), (.right, .left), (.top, .bottom), (.bottom, .top)] {
            let pair = try XCTUnwrap(f.propose(side))
            XCTAssertEqual(pair.apply(using: f.access) { true }, .placed)
            XCTAssertEqual(f.frames, [f.area.half(side), f.area.half(peer), f.original[2]])
            XCTAssertEqual(Set(f.writes), [0, 1])
            f.writes = []
            XCTAssertEqual(try XCTUnwrap(f.propose(side)).apply(using: f.access) { true }, .placed)
            XCTAssertTrue(f.writes.isEmpty)
        }
    }

    func testVerticalPairNeedsTwoNonemptyHalves() throws {
        let f = PairFixture()
        let shelf = DockReservation(screenFrame: f.screen.frame,
            visibleFrame: ScreenGeometry.cocoa(fromQuartz: f.screen.visible, primaryHeight: 800),
            orientation: .bottom, inset: 779)
        f.area = try XCTUnwrap(WindowPairArea(display: f.screen, reservations: [shelf], primaryHeight: 800))
        XCTAssertEqual(f.area.usable.height, 1)
        XCTAssertNil(f.propose(.top))
        XCTAssertNil(f.propose(.bottom))
        XCTAssertNil(f.propose(.top, ratio: .currentTwoThirds))
        XCTAssertNil(f.propose(.bottom, ratio: .currentTwoThirds))
        XCTAssertTrue(f.writes.isEmpty)
    }

    func testVerticalSecondWindowRefusalRestoresSelectedWithoutTouchingThird() throws {
        for side in [PairSide.top, .bottom] {
            let f = PairFixture()
            f.refused = [3]
            let pair = try XCTUnwrap(f.propose(side))
            XCTAssertEqual(pair.apply(using: f.access) { true }, .restored)
            XCTAssertEqual(Array(f.writes.prefix(3)), [0, 0, 1])
            XCTAssertEqual(f.frames, f.original)
            XCTAssertFalse(f.writes.contains(2))
        }
    }

    func testSameWindowAliasedIDUnknownIDAndMismatchedOwnerAreNeverEligible() {
        let f = PairFixture(), a = f.members[0], b = f.members[1]
        XCTAssertNil(f.propose(as: b))
        XCTAssertNil(f.propose(as: PairWindow(owner: b.owner, target: a.target)))
        for id in [0, b.target.windowID] {
            let target = MoveTarget(element: a.target.element, pid: a.owner.pid, windowID: id)
            XCTAssertNil(f.propose(as: PairWindow(owner: a.owner, target: target)))
        }
        let alias = MoveTarget(element: b.target.element, pid: b.owner.pid, windowID: a.target.windowID)
        XCTAssertNil(f.propose(as: PairWindow(owner: b.owner, target: alias)))
        XCTAssertTrue(f.writes.isEmpty)
    }

    func testRejectUnknownOrDifferentDesktopLevelAndOwner() {
        let target = PairFixture().members[0].target
        let valid: [String: Any] = [kCGWindowOwnerPID as String: target.pid, kCGWindowLayer as String: 0,
            kCGWindowNumber as String: target.windowID, kCGWindowIsOnscreen as String: true, kCGWindowAlpha as String: 1]
        XCTAssertTrue(WindowPairAccess.visible(valid, for: target))
        for key in valid.keys {
            var row = valid
            row[key] = nil
            XCTAssertFalse(WindowPairAccess.visible(row, for: target))
            row[key] = key == kCGWindowLayer as String ? 1 : 0
            XCTAssertFalse(WindowPairAccess.visible(row, for: target))
        }
    }

    func testEitherTargetCrossingScreenOrOnNeighborIsRejected() {
        for index in 0...1 {
            let f = PairFixture()
            for x in [-1700, -15, 1200, 1250] {
                f.frames[index].origin.x = CGFloat(x)
                XCTAssertNil(f.propose())
            }
            XCTAssertTrue(f.writes.isEmpty)
        }
    }

    func testStaleMenuOrCapabilityLossNeverWrites() throws {
        for member in 0...1 {
            for fault in 0...7 {
                let f = PairFixture(), target = f.members[member].target
                let pair = try XCTUnwrap(f.propose())
                switch fault {
                case 0: f.focus = 2
                case 1: f.access.current = { $0.pid != target.pid }
                case 2: f.access.standard = { !CFEqual($0, target.element) }
                case 3: f.access.onDesktop = { $0.windowID != target.windowID }
                case 4: f.access.windows.canResize = { !CFEqual($0, target.element) }
                case 5: f.frames[member].origin.x += 1
                case 6: f.access.windows.read = { [unowned f] in
                    $0.pid == target.pid ? nil : f.frames[Int($0.windowID) - 1]
                }
                default: break
                }
                XCTAssertEqual(pair.apply(using: f.access) { fault != 7 }, .unavailable)
                XCTAssertTrue(f.writes.isEmpty)
            }
        }
    }

    func testFocusChangeDuringLastCapabilityReadStopsFirstWrite() throws {
        let f = PairFixture()
        let pair = try XCTUnwrap(f.propose())
        let read = f.access.windows.read
        f.access.windows.read = { [unowned f] target in
            if target.pid == f.members[0].owner.pid { f.focus = 2 }
            return read(target)
        }
        XCTAssertEqual(pair.apply(using: f.access) { true }, .unavailable)
        XCTAssertTrue(f.writes.isEmpty)
    }

    func testEachRefusalRestoresOnlyPreviouslyChangedFrames() throws {
        for ordinal in 1...4 {
            let f = PairFixture()
            f.refused = [ordinal]
            let pair = try XCTUnwrap(f.propose())
            XCTAssertEqual(pair.apply(using: f.access) { true }, ordinal == 1 ? .rejected : .restored)
            XCTAssertEqual(f.frames, f.original)
            XCTAssertFalse(f.writes.contains(2))
        }
    }

    func testSizeRefusalChecksBothOriginalWindowsAfterRestoringTheMove() throws {
        let f = PairFixture()
        f.frames[0].size.width = 800
        let start = f.frames
        let pair = try XCTUnwrap(f.propose(ratio: .currentTwoThirds))
        var readsAfterReturn = [CGWindowID]()
        let read = f.access.windows.read
        f.access.windows.read = { [unowned f] target in
            if f.writes.count == 3 { readsAfterReturn.append(target.windowID) }
            return read(target)
        }
        f.refused = [2] // Position accepted, shrinking the selected window refused.
        XCTAssertEqual(pair.apply(using: f.access) { true }, .restored)
        XCTAssertEqual(f.writes, [0, 0, 0])
        XCTAssertEqual(f.frames, start)
        XCTAssertEqual(Set(readsAfterReturn), Set(f.members.prefix(2).map { $0.target.windowID }))
    }

    func testRefusalDuringRecoveryDoesNotStopIndependentRestoration() throws {
        for ratio in PairRatio.allCases {
            let f = PairFixture()
            f.refused = [4, 5]
            let pair = try XCTUnwrap(f.propose(ratio: ratio))
            XCTAssertEqual(pair.apply(using: f.access) { true }, .incomplete)
            XCTAssertEqual(f.frames[0], f.original[0])
            XCTAssertNotEqual(f.frames[1], f.original[1])
            XCTAssertEqual(f.frames[2], f.original[2])
        }
    }

    func testSecondResizeRefusalDoesNotRestoreThroughAStaleTarget() throws {
        let f = PairFixture()
        f.refused = [4]
        let pair = try XCTUnwrap(f.propose(ratio: .currentTwoThirds))
        f.access.onDesktop = { [unowned f] target in
            f.writes.count < 4 || target.windowID != f.members[0].target.windowID
        }
        XCTAssertEqual(pair.apply(using: f.access) { true }, .incomplete)
        XCTAssertEqual(f.writes, [0, 0, 1, 1, 1])
        XCTAssertEqual(f.frames[1...], f.original[1...])
    }

    func testInterveningEditIsNotOverwrittenAndLastReadChecksBoth() throws {
        for edit in [3, 4] {
            let f = PairFixture()
            let manual = CGRect(x: 58, y: 90, width: 443, height: 401)
            f.afterWrite = { [unowned f] in if $0 == edit { f.frames[0] = manual } }
            XCTAssertEqual(try XCTUnwrap(f.propose()).apply(using: f.access) { true }, .incomplete)
            XCTAssertEqual(f.frames, [manual, f.original[1], f.original[2]])
            XCTAssertFalse(f.writes.dropFirst(2).contains(0))
        }
    }

    func testClampedSizeOrLateFocusChangeDoesNotForceAnotherWrite() throws {
        for focusChanged in [false, true] {
            let f = PairFixture()
            f.afterWrite = { [unowned f] count in
                if count == 2 {
                    if focusChanged { f.focus = 2 } else { f.frames[0].size.width += 1 }
                }
            }
            XCTAssertEqual(try XCTUnwrap(f.propose()).apply(using: f.access) { true }, .incomplete)
            XCTAssertEqual(f.writes, [0, 0])
        }
    }

    func testPrivacyRevocationAfterOneWriteStopsForwardAndRecovery() throws {
        let f = PairFixture()
        XCTAssertEqual(try XCTUnwrap(f.propose()).apply(using: f.access) { f.writes.isEmpty }, .incomplete)
        XCTAssertEqual(f.writes, [0])
    }
}
