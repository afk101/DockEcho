import AppKit
import Carbon.HIToolbox
import XCTest
@testable import DockEcho

@MainActor
final class WindowSearchMinimizeTests: XCTestCase {
    private final class FieldEditor: NSTextView, NSWindowDelegate {
        var keys = [UInt16]()
        override func keyDown(with event: NSEvent) { keys.append(event.keyCode) }
        func windowWillReturnFieldEditor(_ sender: NSWindow, to client: Any?) -> Any? {
            isFieldEditor = true
            return self
        }
    }

    private func send(_ panel: WindowSearchPanel, _ flags: NSEvent.ModifierFlags = .control,
                      repeating: Bool = false, keypad: Bool = false) throws {
        let text = keypad ? "\u{3}" : "\r"
        let key = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
            timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: text,
            charactersIgnoringModifiers: text, isARepeat: repeating, keyCode: UInt16(keypad ? kVK_ANSI_KeypadEnter : kVK_Return)))
        panel.sendEvent(key)
    }

    private func selectTwin(_ f: MoveSearchFixture) throws -> WindowSearchPanel {
        f.keys.defaults.set(true, forKey: WindowSearchDefaults.minimize)
        let panel = try f.open()
        try panel.typeSearch("同名")
        try panel.pressSearchKey(kVK_DownArrow)
        XCTAssertEqual(panel.table.selectedRow, 1)
        return panel
    }

    func testOptInOnlyAndModifierRoutingIncludingMarkedTextAndRepeat() throws {
        let f = try MoveSearchFixture()
        defer { f.stop() }
        XCTAssertFalse(f.keys.defaults.windowSearchMinimize)
        let disabled = try f.open()
        XCTAssertNil(disabled.minimizeButton)
        XCTAssertNil(disabled.onMinimize)
        XCTAssertNil(disabled.query.accessibilityCustomActions())
        let probe = FieldEditor(frame: .zero)
        disabled.makeFirstResponder(nil)
        disabled.delegate = probe
        XCTAssertTrue(disabled.makeFirstResponder(disabled.query))
        try send(disabled)
        XCTAssertEqual(probe.keys, [UInt16(kVK_Return)])
        f.keys.defaults.set(true, forKey: WindowSearchDefaults.moveHere)
        let panel = try selectTwin(f)
        var actions = [String]()
        panel.onChoose = { _ in actions.append("choose") }
        panel.onMove = { _ in actions.append("move") }
        panel.onMinimize = { _ in actions.append("minimize") }
        let button = try XCTUnwrap(panel.minimizeButton)
        let editor = try XCTUnwrap(panel.query.currentEditor() as? NSTextView)
        let custom = try XCTUnwrap(panel.query.accessibilityCustomActions())
        XCTAssertEqual(custom.map(\.name), ["将选中窗口移至本屏", "最小化所选窗口"])
        XCTAssertEqual(button.accessibilityLabel(), "最小化所选窗口")
        XCTAssertTrue(button.accessibilityHelp()?.contains("⌃回车") == true)
        try send(panel, repeating: true)
        for extra: NSEvent.ModifierFlags in [.shift, .command, .function, .option] {
            try send(panel, [.control, extra])
        }
        editor.setMarkedText("同名", selectedRange: NSRange(location: 2, length: 0),
                             replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        XCTAssertTrue(editor.hasMarkedText())
        XCTAssertFalse(try XCTUnwrap(custom[1].handler)())
        button.performClick(nil)
        try send(panel)
        editor.unmarkText()
        XCTAssertTrue(actions.isEmpty, "\(actions)")
        try panel.typeSearch("同名")
        try panel.pressSearchKey(kVK_Return)
        try send(panel, .option)
        try send(panel, [.control, .numericPad], keypad: true)
        XCTAssertEqual(actions, ["choose", "move", "minimize"])
        f.keys.defaults.set(false, forKey: WindowSearchDefaults.minimize)
        f.search.settingsChanged()
        XCTAssertNil(f.search.panel)
        XCTAssertFalse(try XCTUnwrap(custom[1].handler)())
    }

    func testCompactButtonAndVoiceOverActionPreserveTheFieldEditor() throws {
        let f = try MoveSearchFixture()
        defer { f.stop() }
        let samples = try f.open().all
        for width in [WindowSearchLayout.minimum.width, WindowSearchLayout.width] {
            let panel = WindowSearchPanel(frame: .init(x: 0, y: 0, width: width, height: 240),
                                          frontOnly: true, destination: "main", moveHere: true, minimize: true)
            defer { panel.clear() }
            panel.appearance = NSAppearance(named: width < WindowSearchLayout.width ? .darkAqua : .aqua)
            XCTAssertTrue(panel.makeFirstResponder(panel.query))
            let editor = try XCTUnwrap(panel.query.currentEditor())
            let button = try XCTUnwrap(panel.minimizeButton)
            XCTAssertFalse(button.isEnabled)
            panel.append(samples, finished: true)
            try panel.pressSearchKey(kVK_DownArrow)
            var target: AXUIElement?
            panel.onMinimize = { target = $0.window.element }
            let action = try XCTUnwrap(panel.query.accessibilityCustomActions()?.last?.handler)
            XCTAssertTrue(action())
            XCTAssertEqual(target, f.elements[1])
            XCTAssertFalse(action())
            panel.finishMinimize(.unconfirmed, for: samples[1])
            LaunchGroupUI(window: panel).settle()
            let content = try XCTUnwrap(panel.contentView)
            let bounds = button.convert(button.bounds, to: content)
            XCTAssertTrue(content.bounds.contains(bounds))
            XCTAssertFalse(panel.query.convert(panel.query.bounds, to: content).intersects(bounds))
            XCTAssertFalse(panel.scope.convert(panel.scope.bounds, to: content).intersects(bounds))
            XCTAssertGreaterThan(panel.query.bounds.width, 70)
            XCTAssertTrue(panel.firstResponder === editor)
        }
    }

    func testSameTitleSelectionSurvivesDelayedConfirmationAndRefilterWithoutActivation() throws {
        let f = try MoveSearchFixture()
        defer { f.stop() }
        let target = f.elements[1]
        var writes = [AXUIElement]()
        var probes = 0
        f.readMinimized = { element in
            guard CFEqual(element, target), !writes.isEmpty else { return false }
            probes += 1
            return probes > 1
        }
        f.search.minimizeAccess.capable = { _ in true }
        f.search.minimizeAccess.write = { window, current in
            guard current() else { return false }
            writes.append(window.element)
            return false // Timeout does not prove the application ignored the write.
        }
        let panel = try selectTwin(f)
        let editor = try XCTUnwrap(panel.query.currentEditor())
        let button = try XCTUnwrap(panel.minimizeButton)
        button.performClick(nil)
        try send(panel)
        XCTAssertFalse(button.isEnabled)
        XCTAssertFalse(panel.all[1].window.isMinimized)
        f.wait { panel.scope.stringValue == "已最小化" }
        XCTAssertEqual(writes, [target])
        XCTAssertEqual(panel.all.map(\.window.isMinimized), [false, true])
        XCTAssertNil(panel.all[1].location)
        XCTAssertEqual(panel.table.selectedRow, 1)
        XCTAssertTrue(panel.firstResponder === editor)
        XCTAssertEqual(panel.query.stringValue, "同名")
        XCTAssertTrue(f.focused.isEmpty && f.pair.writes.isEmpty)
        try panel.pressSearchKey(kVK_ANSI_2)
        XCTAssertEqual(panel.table.numberOfRows, 1)
        try send(panel)
        XCTAssertFalse(button.isEnabled)
        try panel.pressSearchKey(kVK_Return)
        f.wait { f.search.panel == nil }
        XCTAssertEqual(f.focused.map(\.element), [target])
        XCTAssertEqual(writes, [target])
    }

    func testUnknownStateAndIneligibleTargetsNeverWrite() throws {
        for reason in ["unknown at listing", "unknown now", "external", "read-only", "dialog", "off desktop",
                       "process replaced", "no ID", "spanning", "source changed", "closed", "replacement"] {
            let f = try MoveSearchFixture()
            defer { f.stop() }
            var state: Bool? = reason == "unknown at listing" ? nil : false
            f.readMinimized = { _ in state }
            f.search.minimizeAccess.write = { _, current in
                if current() { XCTFail(reason) }
                return false
            }
            f.search.minimizeAccess.capable = { _ in reason != "read-only" }
            f.search.moveAccess.standard = { _ in reason != "dialog" }
            f.search.moveAccess.onDesktop = { _ in reason != "off desktop" }
            f.search.moveAccess.current = { _ in reason != "process replaced" }
            let panel = try selectTwin(f)
            switch reason {
            case "unknown at listing": state = false
            case "unknown now": state = nil
            case "external": state = true
            case "no ID": f.search.windowID = { _ in 0 }
            case "spanning": f.pair.frames[1].origin.x = -240
            case "source changed": f.pair.frames[1] = f.screens[0].visible.insetBy(dx: 80, dy: 80)
            case "closed": f.elements.removeLast()
            case "replacement": f.elements[1] = f.pair.members[2].target.element
            default: break
            }
            try send(panel)
            f.wait { panel.scope.stringValue != "正在核对…" }
            XCTAssertEqual(panel.all[1].window.isMinimized, reason == "external", reason)
            XCTAssertEqual(panel.scope.stringValue, reason == "external" ? "已最小化" : "无法最小化此窗口", reason)
            XCTAssertEqual(panel.query.stringValue, "同名")
            XCTAssertTrue(f.focused.isEmpty && f.pair.writes.isEmpty)
        }
    }

    func testChangesDuringFinalCheckInvalidatePendingWrite() throws {
        for reason in ["selection", "query", "marked", "filter", "escape", "space", "screens", "privacy", "disabled",
                       "permission", "reorder", "ID", "closed", "minimized", "capability", "drag"] {
            let f = try MoveSearchFixture()
            defer { f.stop() }
            let panel = try selectTwin(f)
            var eligible = true, checked = false
            let number = f.search.windowID
            f.search.windowID = { eligible || reason != "ID" ? number($0) : 0 }
            f.search.minimizeAccess.capable = { _ in eligible || reason != "capability" }
            f.search.minimizeAccess.write = { [unowned f] _, current in
                DispatchQueue.main.sync {
                    checked = true
                    eligible = false
                    switch reason {
                    case "selection": panel.select(0); panel.select(1)
                    case "query": try? panel.typeSearch("同")
                    case "marked":
                        (panel.query.currentEditor() as? NSTextView)?.setMarkedText("同", selectedRange: .init(location: 1, length: 0),
                            replacementRange: .init(location: 0, length: 2))
                    case "filter": panel.localOnly.performClick(nil)
                    case "escape": panel.cancelOperation(nil)
                    case "space": NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
                    case "screens": f.screens.removeLast()
                    case "privacy": f.privacy.presentationProtected = true
                    case "disabled": f.keys.defaults.set(false, forKey: WindowSearchDefaults.minimize)
                    case "permission": f.authorized = false
                    case "reorder": f.elements.reverse()
                    case "closed": f.elements.removeLast()
                    case "minimized": f.minimized = true
                    case "drag": f.search.idle = { false }
                    default: break
                    }
                }
                XCTAssertFalse(current(), reason)
                return false
            }
            try send(panel)
            var drained = false
            WindowMover.queue.async { DispatchQueue.main.async { drained = true } }
            f.wait { drained }
            XCTAssertTrue(checked, reason)
            XCTAssertTrue(f.pair.writes.isEmpty && f.focused.isEmpty)
        }
    }

    func testFailedReadbackNeverClaimsSuccessOrWritesAgain() throws {
        for reply: Bool? in [nil, false] {
            let f = try MoveSearchFixture()
            defer { f.stop() }
            var writes = 0
            f.readMinimized = { _ in writes == 0 ? false : reply }
            f.search.minimizeAccess.capable = { _ in true }
            f.search.minimizeAccess.write = { _, current in
                if current() { writes += 1 }
                return true
            }
            let panel = try selectTwin(f)
            try send(panel)
            f.wait { panel.scope.stringValue.contains("未能确认") }
            XCTAssertEqual(writes, 1)
            XCTAssertTrue(panel.all.allSatisfy { !$0.window.isMinimized })
            XCTAssertTrue(panel.minimizeButton?.isEnabled == true)
            XCTAssertTrue(panel.firstResponder === panel.query.currentEditor())
        }
    }

    func testLateReadbackAfterUserEditDoesNotChangeAnyRow() throws {
        let f = try MoveSearchFixture()
        defer { f.stop() }
        var writes = 0
        f.search.minimizeAccess.capable = { _ in true }
        f.search.minimizeAccess.write = { _, current in
            if current() { writes += 1 }
            return true
        }
        let panel = try selectTwin(f)
        var late = false
        f.readMinimized = { _ in
            guard writes > 0 else { return false }
            DispatchQueue.main.sync {
                try? panel.typeSearch("名")
                late = true
            }
            return true
        }
        try send(panel)
        f.wait { late }
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(writes, 1)
        XCTAssertEqual(panel.query.stringValue, "名")
        XCTAssertEqual(panel.scope.stringValue, "全部应用")
        XCTAssertTrue(panel.all.allSatisfy { !$0.window.isMinimized })
    }
}
