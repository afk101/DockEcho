import AppKit
import XCTest
@testable import DockEcho

@MainActor
private final class TileHost {
    let f = PairFixture()
    let suite = "DockEcho.TileUndo." + UUID().uuidString
    lazy var defaults = UserDefaults(suiteName: suite)!
    lazy var screens = [f.screen]
    var shelves = [DockReservation]()
    var time: TimeInterval = 10
    var focused = [CGWindowID]()
    var panels = [MoveUndoPanel]()
    lazy var privacy = PreviewPrivacy(defaults: defaults) { [unowned self] _ in
        screens.map { PreviewPrivacyDisplay(id: $0.key, name: $0.key,
            frame: ScreenGeometry.cocoa(fromQuartz: $0.frame, primaryHeight: f.screen.frame.height)) }
    }
    lazy var controller: TileUndoController = {
        let c = TileUndoController(defaults: defaults, privacy: privacy)
        c.access = f.access
        c.independent = { _ in true }
        c.idle = { true }
        c.displays = { [unowned self] in screens }
        c.reservations = { [unowned self] in shelves }
        c.now = { [unowned self] in time }
        c.focus = { [unowned self] info, allowed in
            XCTAssertTrue(allowed())
            XCTAssertTrue(info.title.isEmpty)
            focused.append(info.windowID)
        }
        c.present = { [unowned self] in panels.append($0) }
        return c
    }()

    func info(_ index: Int = 0) -> WindowInfo {
        let t = f.members[index].target
        return WindowInfo(element: t.element, windowID: t.windowID, pid: t.pid, title: "同名", isMinimized: false)
    }

    func arrange(_ layout: WindowLayout, index: Int = 0) throws {
        controller.arrange(info(index), owner: f.members[index].owner, on: 1, key: "screen", to: layout) {
            XCTFail("unexpected fallback")
        }
        try finish()
    }

    func ticket(_ index: Int = 0) -> UInt? {
        controller.ticket(for: info(index), on: 1, key: "screen")
    }

    func restore(_ ticket: UInt, index: Int = 0) throws {
        controller.restore(ticket, for: info(index), on: 1, key: "screen")
        try finish()
    }

    func finish() throws {
        let end = Date().addingTimeInterval(2)
        while controller.busy && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        _ = try XCTUnwrap(controller.busy ? nil : true, "AX queue did not settle")
    }

    func stop() {
        controller.reset()
        defaults.removePersistentDomain(forName: suite)
    }
}

@MainActor
final class TileUndoTests: XCTestCase {
    func testExactRoundTripWithOddWidthSideShelfAndSystemReservedBottom() throws {
        let host = TileHost(), f = host.f
        defer { host.stop() }
        host.shelves = [DockReservation(screenFrame: f.screen.frame,
            visibleFrame: ScreenGeometry.cocoa(fromQuartz: f.screen.visible, primaryHeight: 800),
            orientation: .left, inset: 39.4)]
        // Touch the exact bottom and keep the same origin for fill and left.
        f.frames[0] = CGRect(x: 40, y: 20, width: 380, height: 720)
        let start = f.frames
        let layouts: [(WindowLayout, CGFloat, CGFloat)] = [(.maximize, 40, 1161), (.left, 40, 580), (.right, 620, 581)]
        for (layout, x, width) in layouts {
            try host.arrange(layout)
            XCTAssertEqual(f.frames[0], CGRect(x: x, y: 20, width: width, height: 719))
            let ticket = try XCTUnwrap(host.ticket())
            XCTAssertNil(host.ticket(1))
            XCTAssertNil(host.controller.ticket(for: host.info(), on: 2, key: "other"))
            try host.restore(ticket, index: 1)
            XCTAssertEqual(host.ticket(), ticket)
            try host.restore(ticket)
            let count = f.writes.count
            try host.restore(ticket)
            XCTAssertEqual(f.writes.count, count)
            XCTAssertEqual(f.frames, start)
            XCTAssertNil(host.ticket())
        }
        XCTAssertEqual(Set(f.writes), [0])
        XCTAssertEqual(host.focused, [1, 1, 1])
        XCTAssertEqual(host.panels.count, 3)
        XCTAssertTrue(host.panels.allSatisfy { !$0.canBecomeKey && !$0.canBecomeMain && $0.ignoresMouseEvents && $0.button == nil })
    }

    func testDuplicateKeepsOriginalOnlyLatestChangedWindowCanReturn() throws {
        let h = TileHost(), f = h.f
        defer { h.stop() }
        f.frames[0] = f.area.half(.left)
        try h.arrange(.left)
        XCTAssertNil(h.ticket())
        XCTAssertTrue(f.writes.isEmpty)
        try h.arrange(.right)
        let old = try XCTUnwrap(h.ticket())
        let count = f.writes.count
        try h.arrange(.right)
        XCTAssertEqual(f.writes.count, count)
        let current = try XCTUnwrap(h.ticket())
        try h.restore(old)
        XCTAssertEqual(h.ticket(), current)
        try h.restore(current)
        XCTAssertEqual(f.frames[0], f.area.half(.left))
        try h.arrange(.maximize)
        try h.arrange(.left, index: 1)
        XCTAssertNil(h.ticket())
        try h.restore(try XCTUnwrap(h.ticket(1)), index: 1)
        XCTAssertEqual(f.frames, [f.area.usable, f.original[1], f.original[2]])
        XCTAssertNil(h.ticket())
    }

    func testIneligibleActionsUseOriginalPathAndDoNotRecord() {
        let h = TileHost(), f = h.f
        defer { h.stop() }
        var legacy = 0
        let a = h.info(), owner = f.members[0].owner
        let unknown = WindowInfo(element: a.element, windowID: 0, pid: a.pid, title: a.title, isMinimized: false)
        for info in [unknown, a.withMinimized(true), a] {
            if info.windowID != 0 && !info.isMinimized { f.frames[0].origin.x = -500 }
            h.controller.arrange(info, owner: owner, on: 1, key: "screen", to: .left) { legacy += 1 }
            XCTAssertNil(h.ticket())
        }
        XCTAssertEqual(legacy, 3)
        XCTAssertTrue(f.writes.isEmpty)
    }

    func testClampFalseSuccessOrLostMembershipCannotCreateRecord() throws {
        for fault in 0...3 {
            let h = TileHost(), f = h.f
            defer { h.stop() }
            switch fault {
            case 0: f.refused = [2]
            case 1: f.afterWrite = { [unowned f] n in if n == 2 { f.frames[0].size.width += 1 } }
            case 2: h.controller.access.windows.size = { _, _ in true }
            default: h.controller.access.windows.read = { [unowned f] _ in f.writes.count == 2 ? nil : f.frames[0] }
            }
            try h.arrange(.left)
            XCTAssertNil(h.ticket())
            XCTAssertTrue(h.focused.isEmpty)
            XCTAssertEqual(f.frames[1], f.original[1])
        }
    }

    func testRetainedCommandRevalidatesWindowDisplayCapabilitiesAndDeadline() throws {
        for fault in 0...12 {
            let h = TileHost(), f = h.f
            defer { h.stop() }
            try h.arrange(.right)
            let ticket = try XCTUnwrap(h.ticket())
            f.writes.removeAll()
            switch fault {
            case 0: f.frames[0].origin.x -= 1
            case 1: f.frames[0].size.height -= 1
            case 2: h.controller.access.current = { _ in false }
            case 3: h.controller.access.standard = { _ in false }
            case 4: h.controller.access.onDesktop = { _ in false }
            case 5: h.controller.access.windows.read = { _ in nil }
            case 6: h.controller.access.windows.canResize = { _ in false }
            case 7: h.controller.independent = { _ in false }
            case 8: h.screens = [MoveDisplay(id: 1, key: "replacement", frame: f.screen.frame, visible: f.screen.visible)]
            case 9: h.screens = [MoveDisplay(id: 1, key: "screen", frame: f.screen.frame,
                                            visible: f.screen.visible.insetBy(dx: 1, dy: 0))]
            case 10: h.privacy.excludeApp(f.members[0].owner.bundleID, true)
            case 11: h.controller.idle = { false }
            default: h.controller.access.windows.read = { [unowned h] _ in
                DispatchQueue.main.sync { h.time += 2 }
                return h.f.frames[0]
            }
            }
            let unchanged = f.frames
            try h.restore(ticket)
            XCTAssertTrue(f.writes.isEmpty, "fault \(fault)")
            XCTAssertEqual(f.frames, unchanged)
            XCTAssertNil(h.ticket())
        }
    }

    func testObservedEditRetiresRecordEvenIfFrameLaterMatches() throws {
        let h = TileHost(), f = h.f
        defer { h.stop() }
        try h.arrange(.right)
        let ticket = try XCTUnwrap(h.ticket())
        let current = f.frames[0]
        f.frames[0] = f.area.half(.left)
        XCTAssertNil(h.ticket())
        f.frames[0] = current
        XCTAssertNil(h.ticket())
        try h.restore(ticket)
        XCTAssertEqual(f.frames[0], current)
    }

    func testReturnOnlyReversesKnownIntermediateOnceNotClampOrExternalEdit() throws {
        for fault in 0...4 {
            let h = TileHost(), f = h.f
            defer { h.stop() }
            try h.arrange(.maximize)
            let ticket = try XCTUnwrap(h.ticket())
            f.writes = []
            switch fault {
            case 0: f.refused = [1]
            case 1: f.refused = [2]
            case 2: f.refused = [2, 3]
            case 3: f.afterWrite = { [unowned f] n in if n == 1 { f.frames[0].origin.x += 1 } }
            default: h.controller.access.windows.read = { [unowned f] _ in f.writes.isEmpty ? f.frames[0] : nil }
            }
            try h.restore(ticket)
            XCTAssertEqual(f.writes.count, [1, 3, 3, 1, 1][fault])
            if fault <= 1 { XCTAssertEqual(f.frames[0], f.area.usable) }
            if fault == 3 { XCTAssertEqual(f.frames[0].origin.x, 1) }
            XCTAssertEqual(h.focused, [1])
            XCTAssertNil(h.ticket())
        }
    }

    func testInvalidationDuringFinalReadCannotWriteOrRevive() throws {
        for restore in [false, true] {
            let h = TileHost(), f = h.f
            defer { h.stop() }
            try h.arrange(.left)
            let ticket = try XCTUnwrap(h.ticket())
            f.writes = []
            let originalRead = h.controller.access.windows.read
            h.controller.access.windows.read = { [unowned h] target in
                let frame = originalRead(target)
                if !Thread.isMainThread {
                    DispatchQueue.main.sync { h.controller.reset() }
                }
                return frame
            }
            if restore { try h.restore(ticket) } else { try h.arrange(.right) }
            let drained = expectation(description: "pending work finished")
            WindowMover.queue.async { DispatchQueue.main.async { drained.fulfill() } }
            wait(for: [drained], timeout: 2)
            XCTAssertTrue(f.writes.isEmpty)
            XCTAssertEqual(h.focused, [1])
            XCTAssertTrue(h.panels.isEmpty)
            XCTAssertNil(h.ticket())
        }
    }

    func testSameTitleSameNumberReplacementAndMinimizeCannotReuseTicket() throws {
        let h = TileHost(), f = h.f
        defer { h.stop() }
        try h.arrange(.right)
        let ticket = try XCTUnwrap(h.ticket())
        let a = h.info(), b = h.info(1)
        f.writes = []
        for stale in [
            WindowInfo(element: b.element, windowID: a.windowID, pid: a.pid, title: a.title, isMinimized: false),
            WindowInfo(element: a.element, windowID: b.windowID, pid: a.pid, title: a.title, isMinimized: false),
            WindowInfo(element: a.element, windowID: a.windowID, pid: b.pid, title: a.title, isMinimized: false)
        ] {
            XCTAssertNil(h.controller.ticket(for: stale, on: 1, key: "screen"))
            h.controller.restore(ticket, for: stale, on: 1, key: "screen")
            XCTAssertFalse(h.controller.busy)
        }
        XCTAssertEqual(h.ticket(), ticket)
        h.controller.minimized(a)
        try h.restore(ticket)
        XCTAssertTrue(f.writes.isEmpty)
        XCTAssertNil(h.ticket())
    }

    func testCrossDisplayStatusMenuAndTileReturnDoNotConsumeEachOther() throws {
        let h = TileHost(), moves = UndoHost()
        defer { h.stop() }
        let app = AppDelegate(settings: .isolated(moves.defaults, privacy: moves.privacy),
                              notifications: NotificationCenter(), moveUndo: moves.undo,
                              presentMoveNotice: { _ in }, permissionState: { (true, false) })
        let menu = app.startCommands()
        defer { app.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
        moves.complete(try moves.begin())
        let cross = try moves.available()
        try h.arrange(.left)
        try h.restore(try XCTUnwrap(h.ticket()))
        XCTAssertEqual(moves.undo.notice, .available(cross))
        try h.arrange(.right)
        let ticket = try XCTUnwrap(h.ticket())
        let item = try XCTUnwrap(menu.item(withTitle: MoveNoticeLayout.menuTitle))
        menu.performActionForItem(at: menu.index(of: item))
        try moves.wait { moves.undo.notice == .restored }
        XCTAssertEqual(moves.frame, moves.f.before)
        XCTAssertEqual(h.ticket(), ticket)
        try h.restore(ticket)
        XCTAssertEqual(h.f.frames, h.f.original)
    }
}
