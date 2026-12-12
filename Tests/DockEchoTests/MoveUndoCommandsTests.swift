import AppKit
import XCTest
@testable import DockEcho

@MainActor
final class MoveUndoCommandsTests: XCTestCase {
    func testNativeKeyEquivalentAndButtonConsumeCurrentTicketWithoutFocus() throws {
        _ = NSApplication.shared
        let host = UndoHost()
        var panels = [MoveUndoPanel]()
        let settings = DockEchoSettings.isolated(host.defaults, privacy: host.privacy)
        let app = AppDelegate(settings: settings, notifications: NotificationCenter(), moveUndo: host.undo,
                              presentMoveNotice: { panels.append($0) }, permissionState: { (true, false) })
        let menu = app.startCommands()
        defer { app.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
        let title = MoveNoticeLayout.menuTitle
        XCTAssertNil(menu.item(withTitle: title))
        XCTAssertTrue(MoveUndo.current === host.undo)
        host.complete(try host.begin())
        _ = try host.available()
        let item = try XCTUnwrap(menu.item(withTitle: title))
        let first = try XCTUnwrap(panels.first)
        let button = try XCTUnwrap(first.button)
        XCTAssertTrue(button.acceptsFirstMouse(for: nil))
        XCTAssertEqual(button.accessibilityLabel(), title)
        XCTAssertTrue(first.styleMask.contains(.nonactivatingPanel))
        XCTAssertFalse(first.canBecomeKey || first.canBecomeMain || first.isVisible || first.ignoresMouseEvents)
        XCTAssertEqual(first.animationBehavior, .none)
        XCTAssertEqual(item.keyEquivalentModifierMask, [.command, .option])
        let key = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .option],
            timestamp: 0, windowNumber: 0, context: nil, characters: "z", charactersIgnoringModifiers: "z",
            isARepeat: false, keyCode: 6))
        XCTAssertTrue(menu.performKeyEquivalent(with: key))
        try host.wait { host.undo.notice == .restored }
        XCTAssertEqual(host.frame, host.f.before)
        XCTAssertNil(menu.item(withTitle: title))
        XCTAssertTrue(try XCTUnwrap(panels.last).ignoresMouseEvents)
        host.frame = host.f.after
        host.complete(try host.begin())
        let newest = try host.available()
        let current = try XCTUnwrap(menu.item(withTitle: title))
        XCTAssertFalse(current === item)
        button.performClick(nil)
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item))
        XCTAssertEqual(host.undo.notice, .available(newest))
        XCTAssertEqual(host.writes, 2)
        try XCTUnwrap(panels.last?.button).performClick(nil)
        try host.wait { host.undo.notice == .restored }
        XCTAssertEqual(host.writes, 4)
        XCTAssertTrue(panels.allSatisfy { !$0.isVisible && !$0.isKeyWindow && !$0.isMainWindow })
    }

    func testProtectedOrDisabledClearsMenuAndRejectsOldCallback() throws {
        _ = NSApplication.shared
        let host = UndoHost()
        var panel: MoveUndoPanel?
        let app = AppDelegate(settings: .isolated(host.defaults, privacy: host.privacy), notifications: NotificationCenter(),
                              moveUndo: host.undo, presentMoveNotice: { panel = $0 }, permissionState: { (true, false) })
        let menu = app.startCommands()
        defer { app.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
        for pause in [true, false] {
            host.complete(try host.begin())
            _ = try host.available()
            let button = try XCTUnwrap(panel?.button)
            if pause { host.privacy.paused = true } else { host.defaults.set(false, forKey: MoveUndoDefaults.enabled) }
            XCTAssertNil(menu.item(withTitle: MoveNoticeLayout.menuTitle))
            button.performClick(nil)
            XCTAssertNil(host.undo.notice)
            XCTAssertEqual(host.writes, 0)
            host.privacy.paused = false
        }
    }

    func testPairErrorsUseNoUndoActionAndLeaveTheExistingOfferUnobscured() throws {
        _ = NSApplication.shared
        let visible = NSRect(x: -700, y: -50, width: 700, height: 540)
        let offer = MoveUndoPanel(notice: .available(7)) { _ in XCTFail() }
        XCTAssertTrue(offer.place(in: visible))
        XCTAssertNil(MoveUndoPanel(pairResult: .placed))
        for state in [WindowPair.Result.unavailable, .rejected, .restored, .incomplete] {
            let panel = try XCTUnwrap(MoveUndoPanel(pairResult: state))
            XCTAssertTrue(panel.place(in: visible, nearBottom: true))
            XCTAssertFalse(panel.frame.intersects(offer.frame))
            XCTAssertFalse(panel.canBecomeKey || panel.canBecomeMain || panel.isVisible)
            XCTAssertTrue(panel.ignoresMouseEvents)
            XCTAssertNil(panel.button)
            let content = try XCTUnwrap(panel.contentView)
            content.layoutSubtreeIfNeeded()
            func descendants(_ node: NSView) -> [NSView] { [node] + node.subviews.flatMap(descendants) }
            let labels = descendants(content).compactMap { $0 as? NSTextField }
            XCTAssertEqual(labels.count, 2)
            XCTAssertEqual(labels.contains { $0.stringValue.contains("未能完整恢复") }, state == .incomplete)
            for label in labels {
                XCTAssertGreaterThanOrEqual(label.frame.width, label.intrinsicContentSize.width - 1)
                XCTAssertTrue(content.bounds.contains(label.convert(label.bounds, to: content)))
            }
        }
    }

    func testEveryStateFitsOffsetScreenWithoutTruncatingTextOrCrossingBoundary() throws {
        _ = NSApplication.shared
        let visible = NSRect(x: -810, y: 120, width: 810, height: 570)
        for state in [MoveUndo.Notice.available(8), .restored, .invalidDisplay, .invalidWindow, .rejected, .expired] {
            let panel = MoveUndoPanel(notice: state) { _ in XCTFail() }
            XCTAssertFalse(panel.place(in: NSRect(x: 0, y: 0, width: 100, height: 50)))
            XCTAssertTrue(panel.place(in: visible))
            XCTAssertTrue(visible.contains(panel.frame))
            let content = try XCTUnwrap(panel.contentView)
            content.layoutSubtreeIfNeeded()
            func descendants(_ node: NSView) -> [NSView] { [node] + node.subviews.flatMap(descendants) }
            let labels = descendants(content).compactMap { $0 as? NSTextField }
            XCTAssertEqual(labels.count, 2)
            for label in labels {
                XCTAssertFalse(label.isHiddenOrHasHiddenAncestor)
                XCTAssertGreaterThanOrEqual(label.frame.width, label.intrinsicContentSize.width - 1)
                XCTAssertTrue(content.bounds.contains(label.convert(label.bounds, to: content)))
            }
            if let button = panel.button {
                XCTAssertTrue(content.bounds.contains(button.convert(button.bounds, to: content)))
                XCTAssertGreaterThanOrEqual(button.frame.width, MoveNoticeLayout.actionWidth)
            }
        }
    }
}
