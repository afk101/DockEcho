import AppKit
import XCTest
@testable import DockEcho

final class FocusedWindowMoveTests: XCTestCase {
    private let main = MoveDisplay(id: 5, key: "main",
        frame: CGRect(x: 0, y: 0, width: 1200, height: 800),
        visible: CGRect(x: 0, y: 20, width: 1200, height: 750))
    private let left = MoveDisplay(id: 9, key: "left",
        frame: CGRect(x: -800, y: 0, width: 800, height: 600),
        visible: CGRect(x: -800, y: 20, width: 800, height: 580))
    private let top = MoveDisplay(id: 2, key: "top",
        frame: CGRect(x: 0, y: -900, width: 1300, height: 900),
        visible: CGRect(x: 0, y: -880, width: 1300, height: 880))
    private let before = CGRect(x: 200, y: 100, width: 200, height: 200)

    private func plan(_ screens: [MoveDisplay], frame: CGRect? = nil, reservations: [DockReservation] = [],
                      target: FocusedWindowTarget = .next, pointer: CGDirectDisplayID? = nil,
                      shrink: Bool = false, direction: WindowMoveDirection? = nil) -> FocusedWindowMove? {
        FocusedWindowMove(before: frame ?? before, displays: screens, reservations: reservations,
                          target: target, pointer: pointer, shrink: shrink, direction: direction)
    }

    func testTLayoutDirectionsAreNotTheCycleOrThePointer() throws {
        let rightFrame = CGRect(x: 1200, y: 100, width: 750, height: 650)
        let bottomFrame = CGRect(x: 0, y: 800, width: 1150, height: 900)
        let right = MoveDisplay(id: 3, key: "A", frame: rightFrame, visible: rightFrame)
        let bottom = MoveDisplay(id: 4, key: "Z", frame: bottomFrame, visible: bottomFrame)
        for screens in [[main, left, right, bottom], [bottom, right, left, main]] {
            XCTAssertEqual(plan(screens, pointer: left.id)?.destination, bottom)
            XCTAssertEqual(plan(screens, target: .pointer, pointer: left.id)?.destination, left)
            XCTAssertEqual(plan(screens, direction: .left)?.destination, left)
            XCTAssertEqual(plan(screens, target: .pointer, pointer: left.id, direction: .right)?.destination, right)
            XCTAssertNil(plan(screens, direction: .up))
            let down = try XCTUnwrap(plan(screens, direction: .down))
            XCTAssertEqual(down.destination, bottom)
            XCTAssertEqual(plan(screens, frame: down.goal, direction: .up)?.destination, main)
            XCTAssertNil(plan(screens, frame: down.goal, direction: .left)) // 只有对角屏
            XCTAssertNil(plan(screens, frame: down.goal, direction: .down)) // 不绕回
        }
        XCTAssertEqual(plan([top, main, left], direction: .up)?.destination, top)
        XCTAssertNil(plan([main, left], frame: before.offsetBy(dx: -201, dy: 0), direction: .left))
    }

    func testFourEdgesPreferGapThenProjectionAndRejectTiesAndCorners() {
        let square = CGRect(x: 0, y: 0, width: 1000, height: 1000)
        for direction in WindowMoveDirection.allCases {
            func screen(_ id: UInt32, gap: CGFloat, start: CGFloat, length: CGFloat) -> MoveDisplay {
                let rect: CGRect
                switch direction {
                case .left: rect = CGRect(x: -600 - gap, y: start, width: 600, height: length)
                case .right: rect = CGRect(x: 1000 + gap, y: start, width: 600, height: length)
                case .up: rect = CGRect(x: start, y: -600 - gap, width: length, height: 600)
                case .down: rect = CGRect(x: start, y: 1000 + gap, width: length, height: 600)
                }
                return MoveDisplay(id: id, key: "screen\(id)", frame: rect, visible: rect)
            }
            let source = MoveDisplay(id: 10, key: "source", frame: square, visible: square)
            let near = screen(1, gap: 0, start: -120, length: 420)
            let farther = screen(2, gap: 1, start: 300, length: 700)
            let longer = screen(3, gap: 0, start: 300, length: 700)
            let tied = screen(4, gap: 0, start: 700, length: 300)
            let corner = screen(5, gap: 0, start: 1000, length: 500)
            let middle = screen(6, gap: 0, start: 300, length: 400)
            for reversed in [true, false] {
                func result(_ candidates: [MoveDisplay]) -> MoveDisplay? {
                    let screens = candidates + [source]
                    return plan(reversed ? screens.reversed() : screens, direction: direction)?.destination
                }
                XCTAssertEqual(result([near, farther]), near)
                XCTAssertEqual(result([near, longer]), longer)
                XCTAssertNil(result([near, tied]))
                XCTAssertEqual(result([near, tied, middle]), middle)
                XCTAssertNil(result([corner]))
            }
        }
    }

    func testDirectionalFitUsesShelfRegardlessOfPrimaryOrder() throws {
        let shelf = DockReservation(screenFrame: ScreenGeometry.cocoa(fromQuartz: left.frame, primaryHeight: 800),
            visibleFrame: ScreenGeometry.cocoa(fromQuartz: left.visible, primaryHeight: 800), orientation: .left, inset: 80)
        let large = CGRect(x: 0, y: 20, width: 790, height: 630)
        for screens in [[main, left], [left, main]] {
            XCTAssertNil(plan(screens, frame: large, reservations: [shelf], direction: .left))
            let transfer = try XCTUnwrap(plan(screens, frame: large, reservations: [shelf], shrink: true, direction: .left))
            XCTAssertEqual(transfer.goal, CGRect(x: -720, y: 20, width: 720, height: 579))
        }
    }

    func testCycleIgnoresPointerAndEnumerationOrder() throws {
        let two = [main, left]
        let move = try XCTUnwrap(plan(two, pointer: main.id))
        XCTAssertEqual(move.source, main)
        XCTAssertEqual(move.destination, left)
        XCTAssertEqual(move.goal, CGRect(x: -700, y: 59, width: 200, height: 200))
        XCTAssertEqual(plan(two, frame: move.goal)?.destination, main)
        for screens in [[main, top, left], [main, left, top]] {
            XCTAssertEqual(plan(screens)?.destination, left)
            XCTAssertEqual(plan(screens, frame: move.goal)?.destination, top)
            XCTAssertEqual(plan(screens, frame: before.offsetBy(dx: 0, dy: -900))?.destination, main)
            XCTAssertEqual(plan(screens, target: .pointer, pointer: top.id)?.destination, top)
        }
    }

    func testNoImplicitTargetAndRejectAmbiguousScreens() {
        for id: CGDirectDisplayID? in [nil, 0, main.id, 99] {
            XCTAssertNil(plan([main, left], target: .pointer, pointer: id))
        }
        let overlapping = MoveDisplay(id: 3, key: "clone", frame: main.frame, visible: main.visible)
        let alias = MoveDisplay(id: 4, key: left.key, frame: top.frame, visible: top.visible)
        let reused = MoveDisplay(id: left.id, key: top.key, frame: top.frame, visible: top.visible)
        for screens in [[], [main], [main, left, overlapping], [main, left, alias], [main, left, reused]] {
            XCTAssertNil(plan(screens))
        }
    }

    func testBothShelvesAndStrictSourceBounds() throws {
        let screens = [main, left]
        let source = DockReservation(screenFrame: main.frame,
            visibleFrame: ScreenGeometry.cocoa(fromQuartz: main.visible, primaryHeight: 800),
            orientation: .bottom, inset: 80)
        let destination = DockReservation(screenFrame: ScreenGeometry.cocoa(fromQuartz: left.frame, primaryHeight: 800),
            visibleFrame: ScreenGeometry.cocoa(fromQuartz: left.visible, primaryHeight: 800),
            orientation: .left, inset: 80)
        for bad in [CGRect.zero, before.offsetBy(dx: -201, dy: 0), before.offsetBy(dx: 0, dy: -81),
                    before.offsetBy(dx: 0, dy: 421)] {
            XCTAssertNil(plan(screens, frame: bad, reservations: [source], shrink: true))
        }
        XCTAssertNil(plan(screens, reservations: [destination, destination]))
        let large = CGRect(x: 0, y: 20, width: 790, height: 630)
        XCTAssertNil(plan(screens, frame: large))
        XCTAssertNil(plan(screens, frame: CGRect(x: 0, y: 20, width: 790, height: 300),
                          reservations: [destination]))
        let fit = try XCTUnwrap(plan(screens, frame: large, reservations: [source, destination], shrink: true))
        XCTAssertEqual(fit.goal, CGRect(x: -720, y: 20, width: 720, height: 579))
        XCTAssertEqual(plan(screens, shrink: true)?.goal.size, before.size)
    }

    @MainActor func testLegacyAndLocalOnlyPreferences() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let d = f.defaults
        XCTAssertEqual(d.focusedWindowTarget, .next)
        XCTAssertFalse(d.focusedWindowShrink)
        d.set("unknown", forKey: FocusedWindowMoveDefaults.target)
        XCTAssertEqual(d.focusedWindowTarget, .next)
        d.set(FocusedWindowTarget.pointer.rawValue, forKey: FocusedWindowMoveDefaults.target)
        d.set(true, forKey: FocusedWindowMoveDefaults.shrink)
        let reopened = try XCTUnwrap(UserDefaults(suiteName: f.suite))
        XCTAssertEqual(reopened.focusedWindowTarget, .pointer)
        XCTAssertTrue(reopened.focusedWindowShrink)
        let ids = SettingsArchive(defaults: d).items.map(\.id)
        XCTAssertFalse(ids.contains(FocusedWindowMoveDefaults.target))
        XCTAssertFalse(ids.contains(FocusedWindowMoveDefaults.shrink))
    }
}
