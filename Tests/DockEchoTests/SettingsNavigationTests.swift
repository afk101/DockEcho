import AppKit
import XCTest
@testable import DockEcho

final class SettingsNavigationTests: XCTestCase {
    @MainActor func testKeyboardNavigationKeepsGeneralSwitchesAndProjectLimitIsolated() throws {
        _ = NSApplication.shared
        let name = "DockEcho.SettingsNavigationTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }

        let existing = NSApp.windows
        let settings = DockEchoSettingsWindow(defaults: defaults)
        defer { withExtendedLifetime(settings) {} }
        let window = try XCTUnwrap(NSApp.windows.first {
            !existing.contains($0) && $0.title == SettingsWindowText.title
        })
        defer { window.close() }
        let content = try XCTUnwrap(window.contentView)
        func descendants(_ view: NSView) -> [NSView] {
            [view] + view.subviews.flatMap(descendants)
        }
        let sidebar = try XCTUnwrap(descendants(content).compactMap { $0 as? NSTableView }.first)
        func key(_ text: String, code: UInt16, flags: NSEvent.ModifierFlags = []) throws {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
                modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber,
                context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code))
            window.sendEvent(event)
            content.layoutSubtreeIfNeeded()
        }
        func arrow(_ character: Int, keyCode: UInt16) throws {
            XCTAssertTrue(window.makeFirstResponder(sidebar))
            try key(String(try XCTUnwrap(UnicodeScalar(character))), code: keyCode, flags: [.function, .numericPad])
        }

        window.setContentSize(window.minSize)
        content.layoutSubtreeIfNeeded()
        XCTAssertEqual(sidebar.selectedRow, 0)
        let toggles = descendants(content).compactMap { $0 as? NSSwitch }
        XCTAssertEqual(toggles.map(\.state), [.off, .off, .on, .on])
        XCTAssertTrue(defaults.persistentDomain(forName: name)?.isEmpty ?? true)
        let keys = ["includePrimaryScreen", "openOnClickedDisplay", "keepWindowsClearOfDock", "showWindowPreviews"]
        for (toggle, key) in zip(toggles, keys) {
            let wasOn = toggle.state == .on
            toggle.performClick(nil)
            XCTAssertEqual(defaults.object(forKey: key) as? Bool, !wasOn, key)
        }

        try arrow(NSDownArrowFunctionKey, keyCode: 125)
        let field = try XCTUnwrap(descendants(content).compactMap { $0 as? NSTextField }.first { $0.isEditable })
        let picker = try XCTUnwrap(descendants(content).compactMap { $0 as? NSPopUpButton }.first)
        XCTAssertEqual(picker.selectedTag(), 5)
        XCTAssertTrue(picker.selectItem(withTag: 0))
        XCTAssertTrue(picker.sendAction(picker.action, to: picker.target))
        XCTAssertEqual(UserDefaults(suiteName: name)?.object(forKey: "vsCodeRecentProjectLimit") as? Int, 0)

        // With Full Keyboard Access, Tab stops at the picker before the editable field.
        try key("\t", code: 48)
        if window.firstResponder === picker { try key("\t", code: 48) }
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        XCTAssertTrue(window.firstResponder === editor)
        editor.insertText("501", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        try arrow(NSUpArrowFunctionKey, keyCode: 126)
        XCTAssertEqual(descendants(content).compactMap { ($0 as? NSSwitch)?.state }, [.on, .on, .off, .off])
        try arrow(NSDownArrowFunctionKey, keyCode: 125)
        XCTAssertEqual(defaults.vsCodeRecentProjectLimit, 0)
        XCTAssertEqual(field.stringValue, "0")
        XCTAssertEqual(picker.selectedTag(), 0)
        let feedback = try XCTUnwrap(descendants(content).compactMap { $0 as? NSTextField }
            .first { $0.stringValue.contains("仍使用 0 项") })
        XCTAssertTrue(picker.selectItem(withTag: 7))
        XCTAssertTrue(picker.sendAction(picker.action, to: picker.target))
        XCTAssertEqual(feedback.stringValue, SettingsWindowText.customHelp)
        field.selectText(nil)
        let zero = try XCTUnwrap(field.currentEditor() as? NSTextView)
        zero.insertText("0", replacementRange: NSRange(location: 0, length: zero.string.utf16.count))
        XCTAssertEqual(defaults.vsCodeRecentProjectLimit, 7)
        zero.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(UserDefaults(suiteName: name)?.vsCodeRecentProjectLimit, 0)
        XCTAssertEqual(picker.selectedTag(), 0)
    }
}
