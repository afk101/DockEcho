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
                      shrink: Bool = false) -> FocusedWindowMove? {
        FocusedWindowMove(before: frame ?? before, displays: screens, reservations: reservations,
                          target: target, pointer: pointer, shrink: shrink)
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
