import AppKit
import Carbon.HIToolbox
import XCTest
@testable import DockEcho

@MainActor
final class AdjacentFocusControllerTests: XCTestCase {
    private func exercise(_ body: (AdjacentFocusScene, AdjacentFocusController) throws -> Void) rethrows {
        _ = NSApplication.shared
        let scene = AdjacentFocusScene()
        let controller = AdjacentFocusController(defaults: scene.f.defaults, privacy: scene.privacy)
        defer { controller.dismiss(); scene.f.cleanUp() }
        controller.catalog = scene.catalog()
        controller.frontmost = { scene.owner(scene.active) }
        controller.displays = { scene.screens }
        controller.systemFocus = { scene.index($0.element) == scene.active }
        controller.independent = { _ in true }
        controller.hasAccess = { true }
        controller.idle = { true }
        controller.observe = { _, _ in nil }
        controller.present = { _ in }
        controller.prepare = { _ in XCTFail("Unexpected raise"); return false }
        controller.activate = { _ in XCTFail("Unexpected activation"); return false }
        try body(scene, controller)
    }

    private func wait(_ ready: () -> Bool) {
        let limit = Date().addingTimeInterval(2)
        while Date() < limit {
            if ready() { return }
            RunLoop.main.run(until: Date().addingTimeInterval(0.005))
        }
        XCTAssertTrue(ready())
    }

    private func open(_ c: AdjacentFocusController) throws -> WindowSearchPanel {
        c.focus(.right) { true }
        wait { c.panel != nil || !c.busy }
        return try XCTUnwrap(c.panel)
    }

    func testSingleDirectNoTitleNoPointerAndSameAppNeedsNoProcessActivation() {
        exercise { s, c in
            s.listed = [0, 1, 3, 4, 5]
            s.owners[1] = 0
            var raised = [Int]()
            c.prepare = {
                raised.append(s.index($0))
                s.active = s.index($0)
                return true
            }
            c.focus(.right) { true }
            c.focus(.left) { true }
            wait { !c.busy }
            XCTAssertEqual(raised, [1])
            XCTAssertEqual(s.active, 1)
            XCTAssertNil(c.panel)
            XCTAssertTrue(s.reads.isEmpty)
        }
    }

    func testNoTargetNoAccessUnknownSourceMirrorAndNoDirection() {
        exercise { s, c in
            s.listed = [0, 3, 4, 5]
            c.focus(.right) { true }
            wait { !c.busy }
            c.systemFocus = { _ in false }
            c.focus(.left) { true }
            XCTAssertFalse(c.busy, "Another nonactivating panel owns the keyboard")
            c.systemFocus = { _ in true }
            c.catalog.access.pair.focused = { _ in nil }
            c.focus(.left) { true }
            XCTAssertFalse(c.busy)
            c.catalog = s.catalog()
            c.focus(.up) { true }
            XCTAssertFalse(c.busy)
            c.catalog.access.pair.focused = { _ in XCTFail("Disallowed before AX"); return nil }
            c.independent = { $0.id != 2 }
            c.focus(.left) { true }
            XCTAssertFalse(c.busy)
            c.independent = { _ in true }
            c.hasAccess = { false }
            c.focus(.left) { true }
            XCTAssertFalse(c.busy)
            XCTAssertTrue(s.reads.isEmpty)
        }
    }

    func testTwoTwinsKeyboardCancelReentryThenExactCrossProcessHandoff() throws {
        try exercise { s, c in
            var raised = [Int](), activated = [Int]()
            c.prepare = { raised.append(s.index($0)); return true }
            c.activate = {
                s.active = s.index($0.target.element)
                activated.append(s.active)
                return true
            }
            let first = try open(c)
            XCTAssertTrue(first.editingQuery)
            XCTAssertTrue(first.styleMask.contains(.nonactivatingPanel))
            XCTAssertNil(first.minimizedOnly.superview)
            XCTAssertNil(first.onMove)
            XCTAssertNil(first.onMinimize)
            XCTAssertEqual(first.all.map(\.source), ["d2", "d2"])
            XCTAssertTrue(try XCTUnwrap(s.route()).visible.contains(first.frame))
            let old = first.onChoose
            let row = first.all[0]
            try first.pressSearchKey(kVK_DownArrow)
            XCTAssertEqual(first.table.selectedRow, 1)
            c.focus(.left) { true }
            XCTAssertTrue(first === c.panel)
            try first.pressSearchKey(kVK_Escape)
            XCTAssertEqual(s.active, 0)
            XCTAssertFalse(c.busy)
            XCTAssertTrue(first.all.isEmpty)
            XCTAssertTrue(raised.isEmpty)
            let second = try open(c)
            old?(row)
            XCTAssertTrue(c.panel === second)
            try second.typeSearch("会议")
            try second.pressSearchKey(kVK_DownArrow)
            let ui = LaunchGroupUI(window: second)
            ui.settle()
            XCTAssertEqual(second.table.numberOfRows, 2)
            let labels = ui.controls(NSTextField.self).map(\.stringValue)
            XCTAssertTrue(labels.contains("同名 1/2") && labels.contains("同名 2/2"), "\(labels)")
            try second.pressSearchKey(kVK_Return)
            wait { !c.busy }
            XCTAssertEqual(raised, [2])
            XCTAssertEqual(activated, [2])
            XCTAssertEqual(s.active, 2)
        }
    }

    func testProtectionSpaceTopologyAndRegistrationCloseListAndInvalidateRetainedChoice() throws {
        for reason in ["presentation", "privacy", "space", "screen", "disconnect", "key", "gone"] {
            try exercise { s, c in
                var registered = true
                c.focus(.right) { registered }
                wait { c.panel != nil || !c.busy }
                let p = try XCTUnwrap(c.panel)
                let choose = p.onChoose, row = p.all[0]
                switch reason {
                case "presentation": s.privacy.presentationProtected = true
                case "privacy": s.privacy.excludeDisplay("d2", true)
                case "space": NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
                case "screen": NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
                case "disconnect": s.screens.removeLast()
                case "key": registered = false
                default: s.offline.insert(1)
                }
                wait { !c.busy }
                XCTAssertNil(c.panel, reason)
                XCTAssertTrue(p.all.isEmpty && p.query.stringValue.isEmpty && p.table.numberOfRows == 0, reason)
                choose?(row)
                XCTAssertFalse(c.busy)
            }
        }
    }

    func testExpiredChoiceCannotSelectSameTitleOrActivateOwnerAfterPreparation() throws {
        for afterPrepare in [false, true] {
            try exercise { s, c in
                var raises = 0
                func replace() { s.ids[6] = s.ids[1]; s.listed = [0, 6, 2] }
                c.prepare = { _ in raises += 1; replace(); return true }
                let p = try open(c)
                if !afterPrepare { replace() }
                try p.pressSearchKey(kVK_Return)
                wait { !c.busy }
                XCTAssertEqual(raises, afterPrepare ? 1 : 0)
                XCTAssertEqual(s.active, 0)
            }
        }
    }

    func testLateReadAfterProtectionCannotPublishOrCloseNewList() throws {
        try exercise { s, c in
            let release = DispatchSemaphore(value: 0)
            let started = DispatchSemaphore(value: 0)
            let finished = DispatchSemaphore(value: 0)
            c.catalog.title = { _ in
                started.signal()
                _ = release.wait(timeout: .now() + 2)
                finished.signal()
                return "过期批次"
            }
            c.focus(.right) { true }
            wait { started.wait(timeout: .now()) == .success }
            s.privacy.presentationProtected = true
            XCTAssertFalse(c.busy)
            s.privacy.presentationProtected = false
            c.catalog = s.catalog()
            let live = try open(c)
            release.signal()
            wait { finished.wait(timeout: .now()) == .success }
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            XCTAssertTrue(c.panel === live)
            XCTAssertEqual(live.all.map(\.window.title), ["会议记录", "会议记录"])
        }
    }
}
