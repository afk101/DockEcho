import AppKit
import XCTest
@testable import DockEcho

final class OffscreenWindowTests: XCTestCase {
    private let lost = CGRect(x: 1500, y: -55, width: 470, height: 315)
    private let large = CGRect(x: 1500, y: -55, width: 1270, height: 850)

    private func proposal(_ f: PairFixture, frame: CGRect) throws -> (OffscreenWindow, OffscreenArea) {
        let area = try XCTUnwrap(OffscreenArea(displays: [f.screen], key: f.screen.key, reservations: []))
        f.frames[0] = frame
        return (OffscreenWindow(window: f.members[0], original: frame,
                                goal: try XCTUnwrap(area.placement(for: frame, keepSize: false)), title: "同名"), area)
    }

    func testFixedSizeCanMoveButCannotBeShrunk() throws {
        for frame in [lost, large] {
            let f = PairFixture()
            let (choice, area) = try proposal(f, frame: frame)
            f.access.windows.canResize = { _ in false }
            let result = choice.recover(in: area, using: f.access) { true }
            XCTAssertEqual(result, frame == lost ? .moved : .unavailable)
            XCTAssertEqual(f.writes, frame == lost ? [0] : [])
            XCTAssertEqual(f.frames[0], frame == lost ? choice.goal : frame)
            XCTAssertEqual(f.frames[1...], f.original[1...])
        }
    }

    func testManualReturnOtherEditsClosureOrCapabilityChangeInvalidatesSelection() throws {
        for fault in 0..<8 {
            let f = PairFixture()
            let (choice, area) = try proposal(f, frame: lost)
            switch fault {
            case 0: f.frames[0] = f.original[0]
            case 1: f.frames[0].origin.x += 1 // still offscreen
            case 2: f.access.windows.read = { _ in nil }
            case 3: f.access.standard = { _ in false }
            case 4: f.access.onDesktop = { _ in false }
            case 5: f.access.current = { _ in false }
            case 6: f.frames[0].origin.x = f.screen.frame.maxX - 0.5
            default: break
            }
            XCTAssertEqual(choice.recover(in: area, using: f.access) { fault != 7 }, .unavailable)
            XCTAssertTrue(f.writes.isEmpty)
        }
    }

    func testShrinkFirstAndVerifyAfterEachActualWrite() throws {
        let f = PairFixture()
        let (choice, area) = try proposal(f, frame: large)
        var actual = [CGRect]()
        f.afterWrite = { [unowned f] _ in actual.append(f.frames[0]) }
        XCTAssertEqual(choice.recover(in: area, using: f.access) { true }, .resized)
        XCTAssertEqual(actual, [CGRect(origin: large.origin, size: choice.goal.size), choice.goal])
        XCTAssertEqual(f.writes, [0, 0])
        XCTAssertEqual(choice.recover(in: area, using: f.access) { true }, .unavailable)
        XCTAssertEqual(f.writes, [0, 0])
    }

    func testNoFurtherWriteAfterManualReturnLostPermissionOrSizeConstraint() throws {
        for reason in 0..<3 {
            let f = PairFixture()
            let (choice, area) = try proposal(f, frame: large)
            var allowed = true
            f.afterWrite = { [unowned f] _ in
                if reason == 0 { f.frames[0] = f.original[0] }
                if reason == 1 { allowed = false }
                if reason == 2 { f.frames[0].size.width += 10 }
            }
            XCTAssertEqual(choice.recover(in: area, using: f.access) { allowed }, .rejected)
            XCTAssertEqual(f.writes, [0])
        }
    }

    func testPositionRefusalOnlyRestoresOurOwnIntermediateSize() throws {
        let f = PairFixture()
        let (choice, area) = try proposal(f, frame: large)
        f.refused = [2]
        XCTAssertEqual(choice.recover(in: area, using: f.access) { true }, .rejected)
        XCTAssertEqual(f.writes, [0, 0, 0])
        XCTAssertEqual(f.frames[0], large)
        f.writes.removeAll()
        f.refused = []
        f.afterWrite = { [unowned f] count in if count == 2 { f.frames[0].origin.y -= 1 } }
        XCTAssertEqual(choice.recover(in: area, using: f.access) { true }, .rejected)
        XCTAssertEqual(f.writes, [0, 0])
    }

    func testReadbackFollowingResizeCapabilityQueryPreventsRacingWrite() throws {
        let f = PairFixture()
        let (choice, area) = try proposal(f, frame: large)
        f.access.windows.canResize = { [unowned f] _ in f.frames[0] = f.original[0]; return true }
        XCTAssertEqual(choice.recover(in: area, using: f.access) { true }, .unavailable)
        XCTAssertTrue(f.writes.isEmpty)
    }

    func testNoTitleReadForIneligibleWindowOrSourceAndNoResultAfterTitleRace() throws {
        let f = PairFixture()
        let (choice, area) = try proposal(f, frame: large)
        let name = "DockEcho.Offscreen.Catalog." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let privacy = PreviewPrivacy(defaults: defaults) { _ in
            [.init(id: f.screen.key, name: "main", frame: f.screen.frame)]
        }
        var calls = 0, titles = 0
        var catalog = OffscreenCatalog(access: f.access)
        catalog.members = { _ in calls += 1; return [choice.window.target.element] }
        catalog.initialFrame = { _ in f.frames[0] }
        catalog.windowID = { _ in 1 }
        catalog.title = { _ in titles += 1; return "同名" }
        let app = choice.window.owner
        func count(keep: Bool = false) -> Int? {
            catalog.read(app, in: area, policy: privacy.policy(), keepSize: keep) { false }?.count
        }
        privacy.excludeDisplay("unplugged", true)
        XCTAssertEqual(count(), 0)
        privacy.excludeDisplay("unplugged", false)
        privacy.excludeApp(app.bundleID, true)
        XCTAssertEqual(count(), 0)
        XCTAssertEqual(calls, 0)
        privacy.excludeApp(app.bundleID, false)
        XCTAssertEqual(count(keep: true), 0)
        catalog.access.windows.canResize = { _ in false }
        XCTAssertEqual(count(), 0)
        catalog.access = f.access
        catalog.windowID = { _ in 0 }
        XCTAssertEqual(count(), 0)
        catalog.windowID = { _ in 1 }
        catalog.access.onDesktop = { _ in false }
        XCTAssertEqual(count(), 0)
        catalog.access = f.access
        XCTAssertEqual(titles, 0)
        XCTAssertEqual(count(), 1)
        XCTAssertEqual(titles, 1)
        catalog.title = { _ in f.frames[0] = f.original[0]; return "同名" }
        XCTAssertEqual(count(), 0)
        XCTAssertTrue(f.writes.isEmpty)
    }
}
