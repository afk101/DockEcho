import AppKit
import XCTest
@testable import DockEcho

/// S is on the center display. A and B have identical titles. IDs and
/// process names alone are never enough to substitute C for A.
final class AdjacentFocusScene {
    let f: ShortcutFixture
    @MainActor init() { f = ShortcutFixture() }
    let apps = ["source", "target", "other"].enumerated().map {
        WindowSearchApp(pid: pid_t(7000 + $0.offset), bundleID: "test." + $0.element, name: "编辑器")
    }
    let elements = (1...7).map { AXUIElementCreateApplication(pid_t(-7100 - $0)) }
    var ids: [CGWindowID] = [41, 42, 43, 44, 45, 46, 47]
    var frames = [800, 1600, 1800, 100, 1450, 1700, 1600].map { CGRect(x: $0, y: 100, width: 240, height: 180) }
    var owners = [0, 1, 1, 1, 1, 2, 1]
    var listed = [0, 1, 2, 3, 4, 5]
    var normal: Set<Int> = [0, 1, 2, 3, 4, 6]
    var active = 0
    var reads = [Int]()
    var offline = Set<Int>()
    var screens = (0..<3).map { makeDisplay($0, x: CGFloat($0 * 760)) }
    @MainActor lazy var privacy = PreviewPrivacy(defaults: f.defaults) { [unowned self] _ in
        screens.map { PreviewPrivacyDisplay(id: $0.key, name: "显示器", frame: ScreenGeometry.cocoa(fromQuartz: $0.frame, primaryHeight: 800)) }
    }

    static func makeDisplay(_ id: Int, x: CGFloat, y: CGFloat = 0, height: CGFloat = 800) -> MoveDisplay {
        let rect = CGRect(x: x, y: y, width: 760, height: height)
        return MoveDisplay(id: UInt32(id + 1), key: "d\(id)", frame: rect, visible: rect.insetBy(dx: 0, dy: 44))
    }

    func index(_ e: AXUIElement) -> Int { elements.firstIndex { CFEqual(e, $0) }! }
    func owner(_ i: Int) -> WindowSearchApp { apps[owners[i]] }

    @MainActor func route(_ direction: WindowMoveDirection = .right) -> AdjacentFocusRoute? {
        let target = MoveTarget(element: elements[0], pid: apps[0].pid, windowID: ids[0])
        return AdjacentFocusRoute(source: PairWindow(owner: apps[0], target: target),
                                  frame: frames[0], direction: direction, displays: screens, policy: privacy.policy())
    }

    func catalog() -> AdjacentFocusCatalog {
        var c = AdjacentFocusCatalog()
        c.application = { [unowned self] pid in apps.first { $0.pid == pid } }
        c.access.pair.current = { _ in true }
        c.access.pair.focused = { [unowned self] in $0 == owner(active).pid ? elements[active] : nil }
        c.access.windowID = { [unowned self] in ids[index($0)] }
        c.access.frame = { [unowned self] e, _, _ in frames[index(e)] }
        c.access.windows = { [unowned self] pid in listed.filter { owner($0).pid == pid }.map { elements[$0] } }
        c.access.pair.standard = { _ in true }
        c.access.pair.onDesktop = { [unowned self] in !offline.contains(index($0.element)) }
        c.access.normal = { [unowned self] in normal.contains(index($0)) }
        c.title = { [unowned self] in reads.append(index($0)); return "会议记录" }
        c.desktop = { [unowned self] in
            listed.filter { !offline.contains($0) }.map { i in
                NativeFullScreenWindow([kCGWindowOwnerPID as String: owner(i).pid, kCGWindowNumber as String: ids[i],
                    kCGWindowIsOnscreen as String: true, kCGWindowAlpha as String: 1.0, kCGWindowLayer as String: 0,
                    kCGWindowBounds as String: ScreenGeometry.cocoa(fromQuartz: frames[i], primaryHeight: 800).dictionaryRepresentation])!
            }
        }
        return c
    }
}

@MainActor
final class AdjacentFocusTests: XCTestCase {
    func testDirectionUsesFocusedDisplayAndRefusesTieOverlapAndProtectedSourceOrDestination() throws {
        let s = AdjacentFocusScene()
        defer { s.f.cleanUp() }
        XCTAssertEqual(s.route()?.destination.key, "d2")
        XCTAssertEqual(s.route(.left)?.destination.key, "d0")
        XCTAssertNil(s.route(.up))
        for key in ["d1", "d2"] {
            s.privacy.excludeDisplay(key, true)
            XCTAssertNil(s.route())
            s.privacy.excludeDisplay(key, false)
        }
        let center = s.screens[1]
        let primary = s.screens[0]
        s.frames[0].origin.x = 80
        s.screens = [primary, AdjacentFocusScene.makeDisplay(2, x: 760, height: 400),
                     AdjacentFocusScene.makeDisplay(3, x: 760, y: 400, height: 400)]
        XCTAssertNil(s.route())
        s.screens.reverse()
        XCTAssertNil(s.route())
        s.screens = [primary, center, AdjacentFocusScene.makeDisplay(2, x: 759)]
        XCTAssertNil(s.route())
        s.screens = [primary, center]
        s.frames[0].origin.x = 740
        XCTAssertNil(s.route())
    }

    func testOnlyEligibleMembersGetTitlesAndReplacementDuringLabelReadAbortsWholeBatch() async throws {
        let s = AdjacentFocusScene()
        defer { s.f.cleanUp() }
        var c = s.catalog()
        let route = try XCTUnwrap(s.route())
        let snapshot = await c.members(on: route)
        let members = try XCTUnwrap(snapshot)
        XCTAssertEqual(members.map { $0.window.target.windowID }, [42, 43])
        XCTAssertTrue(s.reads.isEmpty)
        s.listed.reverse()
        let results = await c.results(members, on: route)
        XCTAssertEqual(s.reads, [1, 2])
        XCTAssertEqual(results?.map(\.source), ["d2", "d2"])
        c.title = { _ in
            s.listed = [0, 6, 2]
            s.ids[6] = 42
            return "会议记录"
        }
        let changed = await c.results(members, on: route)
        XCTAssertNil(changed)
    }

    func testUnreadableOwnerIsNotAnEmptyBatchAndSingleResultNeedsNoTitle() async throws {
        let s = AdjacentFocusScene()
        defer { s.f.cleanUp() }
        var c = s.catalog()
        s.offline.insert(2)
        let route = try XCTUnwrap(s.route())
        let single = await c.members(on: route)
        XCTAssertEqual(single?.map { $0.window.target.windowID }, [42])
        let titles = await c.results(try XCTUnwrap(single), on: route)
        XCTAssertNil(titles)
        let windows = c.access.windows
        c.access.windows = { $0 == s.apps[2].pid ? nil : windows($0) }
        let incomplete = await c.members(on: route)
        XCTAssertNil(incomplete)
        s.privacy.excludeApp(s.apps[2].bundleID, true)
        s.privacy.excludeApp(s.apps[1].bundleID, true)
        let protected = await c.members(on: try XCTUnwrap(s.route()))
        XCTAssertEqual(protected, [])
        XCTAssertTrue(s.reads.isEmpty)
    }
}
