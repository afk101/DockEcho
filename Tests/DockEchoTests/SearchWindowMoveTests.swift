import AppKit
import XCTest
@testable import DockEcho

final class SearchWindowMoveTests: XCTestCase {
    private let remote = MoveDisplay(id: 2, key: "left",
        frame: CGRect(x: -1000, y: -200, width: 1000, height: 700),
        visible: CGRect(x: -1000, y: -180, width: 960, height: 650))

    private func plan(_ f: PairFixture) throws -> SearchWindowMove {
        try XCTUnwrap(SearchWindowMove(from: f.screen.key, to: remote.key, displays: [f.screen, remote]))
    }

    func testOnlyChosenFixedSizeTwinMovesAndUndoGetsExactReadback() throws {
        let f = PairFixture()
        f.access.windows.canResize = { _ in XCTFail("not resizing"); return false }
        let move = try plan(f).apply(f.members[1], using: f.access) { true }.get()
        XCTAssertEqual(f.writes, [1])
        XCTAssertEqual(move.before, f.original[1])
        XCTAssertEqual(move.after, CGRect(x: -571, y: -38, width: 500, height: 420))
        XCTAssertEqual(move.after, f.frames[1])
        XCTAssertTrue(move.fits([remote, f.screen]))
        XCTAssertEqual(f.access.windows.restore(move) { true }, .restored)
        XCTAssertEqual(f.frames, f.original)
        XCTAssertEqual(f.writes, [1, 1])
    }

    func testMissingDuplicateOrSameScreenNeverGetsAPlan() {
        let source = PairFixture().screen
        let alias = MoveDisplay(id: remote.id, key: "reused", frame: remote.frame, visible: remote.visible)
        for screens in [[source], [remote], [source, remote, alias], [source, remote, source]] {
            XCTAssertNil(SearchWindowMove(from: source.key, to: remote.key, displays: screens))
        }
        XCTAssertNil(SearchWindowMove(from: source.key, to: source.key, displays: [source, remote]))
    }

    func testIneligibleOrChangedWhileCheckingCannotWrite() throws {
        for fault in 0...8 {
            let f = PairFixture()
            switch fault {
            case 0: f.access.standard = { _ in false }
            case 1: f.access.onDesktop = { _ in false }
            case 2: f.access.current = { _ in false }
            case 3: f.access.windows.read = { _ in nil }
            case 4: f.frames[1].origin.x = -1
            case 5: f.frames[1] = remote.visible
            case 6: f.frames[1] = f.screen.frame // extends under the Dock; undo would refuse
            case 7:
                let read = f.access.windows.read
                f.access.windows.read = { [unowned f] target in
                    defer { f.frames[1].origin.x -= 1 }
                    return read(target)
                }
            default: break
            }
            var checks = 0
            let result = try plan(f).apply(f.members[1], using: f.access) {
                checks += 1
                return fault != 8 || checks < 3
            }
            XCTAssertThrowsError(try result.get())
            XCTAssertTrue(f.writes.isEmpty)
        }
    }

    func testShrinkAndUndoOrRestoreOnlyAnUnchangedIntermediateFrame() throws {
        for fault in 0...4 {
            let f = PairFixture()
            let original = f.screen.visible
            f.frames[1] = original
            var allowed = true
            if fault == 1 { f.access.windows.canResize = { _ in false } }
            if fault == 2 { f.refused = [2] }
            f.afterWrite = { [unowned f] _ in
                if fault == 3 { f.frames[1].origin.x += 1 }
                if fault == 4 { allowed = false }
            }
            let result = try plan(f).apply(f.members[1], using: f.access) { allowed }
            if fault == 0 {
                let move = try result.get()
                XCTAssertEqual(move.after, remote.visible)
                XCTAssertEqual(f.access.windows.restore(move) { true }, .restored)
            } else {
                XCTAssertThrowsError(try result.get())
                XCTAssertEqual(f.writes, fault == 1 ? [] : fault == 2 ? [1, 1, 1] : [1])
            }
            if fault <= 2 { XCTAssertEqual(f.frames[1], original) }
        }
    }

    func testSuccessfulSetterWithDifferentReadbackIsNotASuccess() throws {
        let f = PairFixture()
        f.afterWrite = { [unowned f] _ in f.frames[1].origin.y += 1 }
        let result = try plan(f).apply(f.members[1], using: f.access) { true }
        XCTAssertThrowsError(try result.get())
        XCTAssertEqual(f.writes, [1])
    }
}
