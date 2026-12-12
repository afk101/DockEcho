import AppKit
import Carbon.HIToolbox
import XCTest
@testable import DockEcho

extension WindowPinPanel {
    func press(_ code: Int, command: Bool = false) throws {
        let character = try XCTUnwrap([kVK_DownArrow: NSDownArrowFunctionKey, kVK_UpArrow: NSUpArrowFunctionKey,
            kVK_Return: 13, kVK_Escape: 27, kVK_ANSI_E: 101, kVK_Delete: 127][code])
        let text = String(try XCTUnwrap(UnicodeScalar(character)))
        let flags: NSEvent.ModifierFlags = character > 255 ? [.function, .numericPad] : (command ? .command : [])
        sendEvent(try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
            timestamp: 0, windowNumber: windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text,
            isARepeat: false, keyCode: UInt16(code))))
    }

    func typeAlias(_ value: String) throws {
        let editor = try XCTUnwrap(alias.currentEditor() as? NSTextView)
        editor.insertText(value, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
    }
}

@MainActor
final class WindowPinPanelTests: XCTestCase {
    private let visible = NSRect(x: 0, y: 0, width: 338, height: 228)

    private func row(_ index: Int) -> WindowPinRow {
        let app = WindowSearchApp(pid: pid_t(index), bundleID: "sample", name: "编辑器")
        let pin = WindowPin(app: app, element: AXUIElementCreateApplication(app.pid))
        let info = WindowInfo(element: pin.element, windowID: 0, pid: app.pid,
            title: String(repeating: "周末出行计划", count: 20), isMinimized: true)
        return WindowPinRow(pin: pin, result: WindowSearchResult(app: app, window: info, source: "b", screenLabel: "屏幕 2"))
    }

    func testListKeyboardSelectionScrollAndCommands() throws {
        _ = NSApplication.shared
        let items = (1...WindowPinDefaults.capacity).map(row)
        let frame = try XCTUnwrap(WindowPinPanel.placement(in: visible, count: items.count, editing: false))
        XCTAssertTrue(visible.contains(frame))
        let panel = WindowPinPanel(frame: frame)
        XCTAssertEqual(panel.animationBehavior, .none)
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
        panel.list(items, total: items.count)
        let content = try XCTUnwrap(panel.contentView)
        content.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertTrue(panel.firstResponder === panel.table)
        XCTAssertFalse(panel.isVisible)
        let cell = try XCTUnwrap(panel.table.view(atColumn: 0, row: 0, makeIfNecessary: false) as? NSTableCellView)
        let title = try XCTUnwrap(cell.textField)
        XCTAssertEqual(title.stringValue, items[0].result.window.title)
        XCTAssertGreaterThan(title.bounds.width, 96)
        XCTAssertTrue(cell.bounds.contains(title.convert(title.bounds, to: cell)))
        for button in [panel.primary, panel.secondary] {
            XCTAssertTrue(content.bounds.contains(button.convert(button.bounds, to: content)))
        }
        var actions = [String]()
        panel.onEdit = { actions.append("edit\($0.pin.app.pid)") }
        panel.onOpen = { actions.append("open\($0.pin.app.pid)") }
        panel.onRemove = { actions.append("remove\($0.pin.app.pid)") }
        panel.onDismiss = { actions.append("cancel") }
        for _ in items.dropFirst() { try panel.press(kVK_DownArrow) }
        XCTAssertTrue(panel.table.visibleRect.contains(panel.table.rect(ofRow: items.count - 1)))
        try panel.press(kVK_Return)
        try panel.press(kVK_UpArrow)
        try panel.press(kVK_ANSI_E, command: true)
        try panel.press(kVK_Delete, command: true)
        try panel.press(kVK_Escape)
        XCTAssertEqual(actions, ["open6", "edit5", "remove5", "cancel"])
        panel.clear()
        XCTAssertEqual(panel.table.numberOfRows, 0)
    }

    func testEscapeDismissesEmptyAndRestrictedLists() throws {
        _ = NSApplication.shared
        let frame = try XCTUnwrap(WindowPinPanel.placement(in: visible, count: 0, editing: false))
        for hint in [nil, "此屏幕受预览隐私限制"] {
            let panel = WindowPinPanel(frame: frame)
            panel.list([], total: 0, hint: hint)
            var dismissed = false
            panel.onDismiss = { dismissed = true }
            try panel.press(kVK_Escape)
            XCTAssertTrue(dismissed)
            panel.clear()
        }
    }

    func testAliasIMEPartialTextAndBounds() throws {
        _ = NSApplication.shared
        let frame = try XCTUnwrap(WindowPinPanel.placement(in: visible, count: 1, editing: true))
        let panel = WindowPinPanel(frame: frame)
        panel.edit(row(5), existing: true, total: 1)
        var saved = [String]()
        panel.onSave = { _, title in saved.append(title) }
        let editor = try XCTUnwrap(panel.alias.currentEditor() as? NSTextView)
        editor.setMarkedText("zhong", selectedRange: NSRange(location: 5, length: 0),
                             replacementRange: NSRange(location: 0, length: 0))
        XCTAssertTrue(editor.hasMarkedText())
        XCTAssertFalse(panel.control(panel.alias, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        editor.unmarkText()
        try panel.typeAlias(String(repeating: "中", count: 41))
        try panel.press(kVK_Return)
        XCTAssertFalse(panel.primary.isEnabled)
        XCTAssertTrue(saved.isEmpty)
        let value = String(repeating: "中", count: 40)
        try panel.typeAlias(value)
        let content = try XCTUnwrap(panel.contentView)
        content.layoutSubtreeIfNeeded()
        XCTAssertTrue(content.bounds.contains(panel.alias.convert(panel.alias.bounds, to: content)))
        try panel.press(kVK_Return)
        XCTAssertEqual(saved, [value])
        panel.clear()
        XCTAssertNil(panel.editing)
        XCTAssertTrue(panel.alias.stringValue.isEmpty)
        XCTAssertTrue(editor.string.isEmpty)
    }
}
