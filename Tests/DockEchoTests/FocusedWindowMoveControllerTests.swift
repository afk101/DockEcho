import AppKit
import XCTest
@testable import DockEcho

@MainActor
final class FocusedWindowMoveControllerTests: XCTestCase {
    private let other = MoveDisplay(id: 2, key: "other",
        frame: CGRect(x: -900, y: 60, width: 900, height: 620),
        visible: CGRect(x: -900, y: 90, width: 900, height: 590))

    private func exercise(neighbors: [MoveDisplay]? = nil,
                          _ body: (PairFixture, UserDefaults, PreviewPrivacy, FocusedWindowMoveController) throws -> Void) rethrows {
        _ = NSApplication.shared
        let keys = ShortcutFixture()
        defer { keys.cleanUp() }
        let f = PairFixture(), screens = [f.screen] + (neighbors ?? [other])
        let privacy = PreviewPrivacy(defaults: keys.defaults) { _ in
            screens.map { PreviewPrivacyDisplay(id: $0.key, name: $0.key,
                frame: ScreenGeometry.cocoa(fromQuartz: $0.frame, primaryHeight: 800)) }
        }
        let controller = FocusedWindowMoveController(defaults: keys.defaults, privacy: privacy)
        configure(controller, using: f, screens: screens)
        try body(f, keys.defaults, privacy, controller)
    }

    private func configure(_ controller: FocusedWindowMoveController, using f: PairFixture, screens: [MoveDisplay]) {
        controller.access = f.access
        controller.displays = { screens }
        controller.frontmost = { f.members[1].owner }
        controller.windowID = { _ in f.members[1].target.windowID }
        controller.initialFrame = { _ in f.frames[1] }
        controller.independent = { _ in true }
        controller.idle = { true }
        controller.hasAccess = { true }
    }

    private func wait(_ done: () -> Bool) {
        let deadline = Date().addingTimeInterval(2)
        while !done() && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(done())
    }

    func testBothTargetsOnlyMoveExactMemberAndIssueOneVerifiedUndo() throws {
        for target in [FocusedWindowTarget.next, .pointer] {
            exercise { f, defaults, privacy, controller in
                defaults.set(target.rawValue, forKey: FocusedWindowMoveDefaults.target)
                controller.access.windows.canResize = { _ in XCTFail("不需要缩放"); return false }
                let undo = MoveUndo(defaults: defaults, privacy: privacy, displays: controller.displays,
                                    access: controller.access.windows, idle: { true })
                let saved = MoveUndo.current
                MoveUndo.current = undo
                defer { MoveUndo.current = saved }
                let pointer = target == .pointer ? other.id : nil
                controller.move(pointer: pointer) { true }
                controller.move(pointer: pointer) { true }
                XCTAssertTrue(controller.busy)
                wait { undo.notice != nil }
                guard case .available(let ticket) = undo.notice else { return XCTFail("缺少撤销") }
                XCTAssertEqual(f.writes, [1])
                XCTAssertTrue(other.visible.contains(f.frames[1]))
                undo.undo(ticket)
                wait { undo.notice == .restored }
                XCTAssertEqual(f.frames, f.original)
                XCTAssertEqual(f.writes, [1, 1])
            }
        }
    }

    func testDirectionalShortcutUsesItsOwnRegistrationAndOnlyMovesTheFocusedWindow() throws {
        try exercise { f, defaults, privacy, fixture in
            defaults.set("pointer", forKey: FocusedWindowMoveDefaults.target)
            let registrar = TestShortcutRegistrar(), center = NotificationCenter()
            let keys = DockEchoShortcuts(defaults: defaults, registrar: registrar, notifications: center) {
                XCTFail("方向快捷键不能采样指针"); return nil
            }
            let undo = MoveUndo(defaults: defaults, privacy: privacy, displays: fixture.displays,
                                access: f.access.windows, idle: { true })
            let settings = DockEchoSettings.isolated(defaults, shortcuts: keys, privacy: privacy)
            let host = AppDelegate(settings: settings, notifications: center, moveUndo: undo,
                                   presentMoveNotice: { _ in }, permissionState: { (false, false) })
            _ = host.startCommands()
            defer { host.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
            let controller = host.focusedMove
            configure(controller, using: f, screens: fixture.displays())
            let key = try XCTUnwrap(ShortcutKey(code: 2, flags: [.command, .option]))
            keys.beginRecording(.moveWindowLeft)
            keys.finishRecording(key)
            let press = try XCTUnwrap(registrar.callbacks[key])
            press()
            XCTAssertTrue(controller.busy)
            keys.setEnabled(false, for: .moveWindowLeft)
            wait { !controller.busy }
            keys.setEnabled(true, for: .moveWindowLeft)
            press()
            XCTAssertFalse(controller.busy)
            XCTAssertTrue(f.writes.isEmpty)
            XCTAssertNil(undo.notice)
            try XCTUnwrap(registrar.callbacks[key])()
            wait { undo.notice != nil }
            guard case .available(let ticket) = undo.notice else { return XCTFail("缺少撤销") }
            XCTAssertEqual(f.writes, [1])
            XCTAssertTrue(other.visible.contains(f.frames[1]))
            undo.undo(ticket)
            wait { undo.notice == .restored }
            XCTAssertEqual(f.frames, f.original)
            XCTAssertEqual(f.writes, [1, 1])
        }
    }

    func testDirectionalAmbiguityAndMissingNeighborNeverWrite() {
        let a = CGRect(x: -900, y: 0, width: 900, height: 400)
        let b = a.offsetBy(dx: 0, dy: 400)
        let neighbors = [MoveDisplay(id: 2, key: "a", frame: a, visible: a),
                         MoveDisplay(id: 3, key: "b", frame: b, visible: b)]
        exercise(neighbors: neighbors) { f, _, _, controller in
            f.frames[1].size.height = 250 // Both neighbors would fit.
            for direction in WindowMoveDirection.allCases {
                controller.move(pointer: 2, direction: direction) { true }
                XCTAssertFalse(controller.busy)
            }
            XCTAssertTrue(f.writes.isEmpty)
        }
    }

    func testIneligibleBeforeFocusDoesNotReadAX() {
        for fault in ["expired", "single", "mirror", "permission", "presentation", "pause", "app", "self", "pointer"] {
            exercise { f, defaults, privacy, controller in
                controller.access.focused = { _ in XCTFail(fault); return nil }
                switch fault {
                case "single": controller.displays = { [f.screen] }
                case "mirror": controller.independent = { $0.id == 1 }
                case "permission": controller.hasAccess = { false }
                case "presentation": privacy.presentationProtected = true
                case "pause": privacy.paused = true
                case "app": privacy.excludeApp(f.members[1].owner.bundleID, true)
                case "self": controller.frontmost = { WindowSearchApp(pid: getpid(), bundleID: "self", name: "测试") }
                case "pointer": defaults.set(FocusedWindowTarget.pointer.rawValue, forKey: FocusedWindowMoveDefaults.target)
                default: break
                }
                controller.move(pointer: nil) { fault != "expired" }
                XCTAssertFalse(controller.busy)
                XCTAssertTrue(f.writes.isEmpty)
            }
        }
    }

    func testQueuedActionNeverRetargetsAfterChangeOrExpiry() {
        checkQueuedMove(direction: nil)
    }

    func testQueuedDirectionalMovesRecheckProtectionAndFocus() {
        checkQueuedMove(direction: .left)
    }

    private func checkQueuedMove(direction: WindowMoveDirection?) {
        for fault in ["focus", "frame", "app", "identity", "permission", "mirror", "disconnect", "reservation",
                      "privacy", "source", "destination", "space", "timeout", "disabled", "target", "drag", "protect"] {
            exercise { f, defaults, privacy, controller in
                let gate = DispatchSemaphore(value: 0)
                WindowMover.queue.async { _ = gate.wait(timeout: .now() + 3) }
                var active = true
                controller.move(pointer: nil, direction: direction) { active }
                XCTAssertTrue(controller.busy, fault)
                switch fault {
                case "focus": f.focus = 0
                case "frame": f.frames[1].origin.x += 1
                case "app": controller.frontmost = { f.members[0].owner }
                case "identity":
                    let replacement = MoveDisplay(id: other.id, key: "replacement", frame: other.frame, visible: other.visible)
                    controller.displays = { [f.screen, replacement] }
                case "permission": controller.hasAccess = { false }
                case "mirror": controller.independent = { _ in false }
                case "disconnect": controller.displays = { [f.screen] }
                case "reservation":
                    controller.reservations = { [DockReservation(screenFrame: f.screen.frame,
                        visibleFrame: ScreenGeometry.cocoa(fromQuartz: f.screen.visible, primaryHeight: 800),
                        orientation: .bottom, inset: 200)] }
                case "privacy": privacy.paused = true; privacy.paused = false
                case "protect": privacy.presentationProtected = true
                case "source": privacy.excludeDisplay(f.screen.key, true)
                case "destination": privacy.excludeDisplay(other.key, true)
                case "space": NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
                case "timeout": controller.now = { .infinity }
                case "disabled": active = false
                case "target": defaults.set(FocusedWindowTarget.pointer.rawValue, forKey: FocusedWindowMoveDefaults.target)
                case "drag": controller.idle = { false }
                default: XCTFail(fault)
                }
                gate.signal()
                wait { !controller.busy }
                if fault == "target", direction != nil {
                    XCTAssertEqual(f.writes, [1]) // “目标屏幕”只控制原快捷键。
                    XCTAssertTrue(other.visible.contains(f.frames[1]))
                } else {
                    XCTAssertTrue(f.writes.isEmpty, fault)
                }
            }
        }
    }

    func testNoWriteForIneligibleWindowOrRestrictedScreen() {
        for fault in ["standard", "desktop", "process", "member", "id", "source", "destination", "focus"] {
            exercise { f, _, privacy, controller in
                switch fault {
                case "standard": controller.access.standard = { _ in false }
                case "desktop": controller.access.onDesktop = { _ in false }
                case "process": controller.access.current = { _ in false }
                case "member": controller.access.windows.read = { _ in nil }
                case "id": controller.windowID = { _ in 0 }
                case "source": privacy.excludeDisplay(f.screen.key, true)
                case "destination": privacy.excludeDisplay(other.key, true)
                case "focus": controller.access.focused = { _ in nil }
                default: XCTFail(fault)
                }
                controller.move(pointer: nil) { true }
                wait { !controller.busy }
                XCTAssertTrue(f.writes.isEmpty, fault)
            }
        }
    }

    func testShrinkingRevalidatesFocusAndRollsBackOnlyExactIntermediateFrame() throws {
        for fault in ["ok", "noSize", "rejectSize", "rejectMove", "focus", "privacy", "edit", "clamp"] {
            let f = PairFixture()
            let before = CGRect(x: 20, y: 40, width: 950, height: 660)
            f.frames[1] = before
            let plan = try XCTUnwrap(FocusedWindowMove(before: before, displays: [f.screen, other],
                reservations: [], target: .next, pointer: nil, shrink: true))
            var permitted = true
            if fault == "noSize" { f.access.windows.canResize = { _ in false } }
            if fault == "rejectSize" { f.refused = [1] }
            if fault == "rejectMove" { f.refused = [2] }
            f.afterWrite = { [unowned f] index in
                if fault == "focus" { f.focus = 2 }
                if fault == "privacy" { permitted = false }
                if fault == "edit" || (fault == "clamp" && index == 2) { f.frames[1].origin.y += 2 }
            }
            let moved = plan.apply(f.members[1], using: f.access) { permitted }
            if fault == "ok" {
                let move = try XCTUnwrap(moved)
                XCTAssertEqual(move.after, plan.goal)
                XCTAssertEqual(f.access.windows.restore(move) { true }, .restored)
                XCTAssertEqual(f.frames[1], before)
            } else {
                XCTAssertNil(moved, fault)
                let expected = ["noSize": 0, "rejectMove": 3, "clamp": 2][fault] ?? 1
                XCTAssertEqual(f.writes, Array(repeating: 1, count: expected), fault)
                if ["noSize", "rejectSize", "rejectMove"].contains(fault) { XCTAssertEqual(f.frames[1], before) }
            }
        }
    }
}
