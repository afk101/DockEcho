import AppKit
import XCTest
@testable import DockEcho

@MainActor
final class PinSetEntryTests: XCTestCase {
    func testDisplayPageHasAnIndependentOptInAndStatusMenu() throws {
        _ = NSApplication.shared
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = DockEchoSettings.isolated(defaults)
        let app = settings.isolatedHost().app
        let menu = app.startCommands()
        defer { app.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
        let before = Set(NSApp.windows)
        let owner = DockEchoSettingsWindow(settings: settings)
        defer { withExtendedLifetime(owner) {} }
        let window = try XCTUnwrap(NSApp.windows.first { !before.contains($0) && $0.title == SettingsWindowText.title })
        defer { window.close() }
        let ui = LaunchGroupUI(window: window)
        ui.settle()
        let sidebar = try XCTUnwrap(ui.controls(NSTableView.self).first)
        let row = try XCTUnwrap(SettingsCategory.allCases.firstIndex(of: .displays))
        sidebar.selectRowIndexes(IndexSet(integer: row - 1), byExtendingSelection: false)
        XCTAssertTrue(window.makeFirstResponder(sidebar))
        let arrow = String(try XCTUnwrap(UnicodeScalar(NSDownArrowFunctionKey)))
        window.sendEvent(try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
            modifierFlags: [.function, .numericPad], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: arrow, charactersIgnoringModifiers: arrow, isARepeat: false, keyCode: 125)))
        XCTAssertEqual(sidebar.selectedRow, row)
        ui.settle()
        let root = try XCTUnwrap(menu.item(withTitle: "固定工具集"))
        XCTAssertTrue(root.isHidden)
        let toggle = try XCTUnwrap(ui.controls(NSSwitch.self).min {
            $0.convert($0.bounds, to: nil).midY < $1.convert($1.bounds, to: nil).midY
        })
        XCTAssertEqual(toggle.state, .off)
        toggle.performClick(nil)
        ui.settle()
        XCTAssertFalse(root.isHidden)
        try ui.click("新建工具集")
        XCTAssertNotNil(root.submenu?.item(withTitle: "跟随系统"))
        XCTAssertEqual(root.submenu?.item(withTitle: "新工具集")?.state, .on)
        let bytes = try XCTUnwrap(defaults.data(forKey: PinSetDefaults.key))
        let name = try XCTUnwrap(SettingsSearchIndex.item("pin-name"))
        let field = try XCTUnwrap(SettingsSearchLocation(name, in: try XCTUnwrap(window.contentView))?.control as? NSTextField)
        XCTAssertTrue(window.makeFirstResponder(field))
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.insertText("未提交组名", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        settings.privacy.presentationProtected = true
        ui.settle()
        XCTAssertNil(field.window)
        XCTAssertNil(root.submenu)
        sidebar.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        ui.settle()
        XCTAssertTrue(ui.controls(NSButton.self).allSatisfy { $0.title != "新建工具集" })
        XCTAssertEqual(defaults.data(forKey: PinSetDefaults.key), bytes)
    }
}
