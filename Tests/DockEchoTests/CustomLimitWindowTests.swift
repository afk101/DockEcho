import AppKit
import XCTest
@testable import DockEcho

final class CustomLimitWindowTests: XCTestCase {
    @MainActor func testCommitOnEndEditingAndInvalidDraftsKeepTheLastLimit() throws {
        _ = NSApplication.shared
        let name = "DockEcho.CustomLimitWindowTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }

        let settings = DockEchoSettingsWindow(defaults: defaults)
        settings.show()
        let window = try XCTUnwrap(NSApp.windows.first { $0.title == "DockEcho 设置" })
        defer { window.close() }
        func descendants(_ view: NSView) -> [NSView] {
            [view] + view.subviews.flatMap(descendants)
        }
        let views = descendants(try XCTUnwrap(window.contentView))
        let picker = try XCTUnwrap(views.compactMap { $0 as? NSPopUpButton }.first)
        let fields = views.compactMap { $0 as? NSTextField }
        let field = try XCTUnwrap(fields.first { $0.isEditable })
        let feedback = try XCTUnwrap(fields.first { $0.stringValue == SettingsWindowText.customHelp })
        XCTAssertEqual(field.stringValue, "5")
        XCTAssertEqual(picker.itemArray.filter { !$0.isSeparatorItem }.map(\.tag), Array(0...7) + [10, 15, 20, -1])

        for value in [10, 15, 20] {
            XCTAssertTrue(picker.selectItem(withTag: value))
            XCTAssertTrue(picker.sendAction(picker.action, to: picker.target))
            XCTAssertEqual(defaults.vsCodeRecentProjectLimit, value)
            XCTAssertEqual(field.stringValue, String(value))
        }
        XCTAssertTrue(picker.selectItem(withTag: VSCodeRecentProjectLimit.customTag))
        XCTAssertTrue(picker.sendAction(picker.action, to: picker.target))
        func replaceDraft(_ text: String) throws -> NSTextView {
            field.selectText(nil)
            let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
            editor.insertText(text, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
            return editor
        }
        let editor = try replaceDraft("2")
        XCTAssertEqual(defaults.vsCodeRecentProjectLimit, 20)
        editor.insertText("5", replacementRange: NSRange(location: 1, length: 0))
        XCTAssertEqual(defaults.vsCodeRecentProjectLimit, 20)
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(defaults.vsCodeRecentProjectLimit, 25)

        for invalid in ["", "-1", "0.5", "501", "18446744073709551616", "2a"] {
            _ = try replaceDraft(invalid)
            XCTAssertTrue(window.makeFirstResponder(picker))
            XCTAssertEqual(defaults.vsCodeRecentProjectLimit, 25, invalid)
            XCTAssertEqual(field.stringValue, "25", invalid)
            XCTAssertTrue(feedback.stringValue.contains("仍使用 25 项"), invalid)
        }
        let tab = try replaceDraft("8")
        tab.doCommand(by: #selector(NSResponder.insertTab(_:)))
        XCTAssertEqual(defaults.vsCodeRecentProjectLimit, 8)
        _ = try replaceDraft("501")
        window.performClose(nil)
        XCTAssertTrue(window.isVisible)
        XCTAssertTrue(feedback.stringValue.contains("仍使用 8 项"))
        _ = try replaceDraft("500")
        window.performClose(nil)
        XCTAssertFalse(window.isVisible)
        XCTAssertEqual(defaults.vsCodeRecentProjectLimit, 500)
        settings.show()
        XCTAssertEqual(field.stringValue, "500")
        XCTAssertEqual(picker.selectedTag(), VSCodeRecentProjectLimit.customTag)
    }
}
