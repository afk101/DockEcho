import AppKit
import XCTest
@testable import DockEcho

extension DockEchoSettings {
    @MainActor func isolatedHost() -> (app: AppDelegate, tools: ToolPanel) {
        let tools = ToolPanel(defaults: controller.defaults, viewport: { _ in nil }) { _ in XCTFail("unexpected tools") }
        controller.panels.tools = tools
        controller.panels.fileTray = OffscreenTray(store: FileTrayStore(), defaults: controller.defaults)
        let host = AppDelegate(settings: self, notifications: NotificationCenter(), permissionState: { (false, false) })
        return (host, tools)
    }

    @MainActor static func isolated(_ defaults: UserDefaults, shortcuts: DockEchoShortcuts? = nil, privacy: PreviewPrivacy? = nil,
                                    controller: DockController? = nil) -> Self {
        let dock = SampleDock(id: CGMainDisplayID())
        let controller = controller ?? DockController(realDock: dock, defaults: defaults, cover: dock) { _ in }
        let login = LoginItemService(status: { .disabled }, setEnabled: { _ in XCTFail("login") },
                                     openSettings: { XCTFail("settings"); return false })
        let updates = ReleaseSettings(lookup: { XCTFail("unexpected update"); return .unavailable },
                                      open: { _ in XCTFail("open"); return false })
        let manager = shortcuts ?? DockEchoShortcuts(defaults: defaults, registrar: TestShortcutRegistrar(),
                                          notifications: NotificationCenter(), pointerDisplay: { nil })
        // Keep a real display's UUID and localized name out of exported samples.
        let privacy = privacy ?? PreviewPrivacy(defaults: defaults) { _ in
            [PreviewPrivacyDisplay(id: "SAMPLE", name: "示例屏幕", frame: NSRect(x: 0, y: 0, width: 1920, height: 1080))]
        }
        let actions = PermissionActions(accessibilityAvailable: { XCTFail("AX access"); return false },
            requestAccessibility: { XCTFail("AX request") }, requestRecording: { XCTFail("recording request"); return false },
            open: { _ in XCTFail("open System Settings") })
        return Self(controller: controller, previews: PreviewPreferences(defaults: defaults),
                    privacy: privacy, folders: FolderPreviewPreferences(defaults: defaults),
                    permissions: PermissionStatus(privacy: privacy, reports: { _ in (false, false) }, probe: { $0(nil) }, actions: actions),
                    system: SystemSettingsGroups(login: LoginItemSettings(service: login),
                                                 updates: updates, shortcuts: manager),
                    setMoveEnabled: { defaults.set($0, forKey: GeneralPreference.openOnClickedDisplay.key) })
    }
}

final class SettingsNavigationTests: XCTestCase {
    @MainActor func testKeyboardNavigationKeepsGeneralSwitchesAndProjectLimitIsolated() throws {
        _ = NSApplication.shared
        let name = "DockEcho.SettingsNavigationTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }

        let existing = NSApp.windows
        let settings = DockEchoSettingsWindow(settings: .isolated(defaults))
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
        let titles = (0..<sidebar.numberOfRows).map {
            (sidebar.view(atColumn: 0, row: $0, makeIfNecessary: true) as? NSTableCellView)?.textField?.stringValue
        }
        XCTAssertEqual(titles, ["通用", "最近项目", "应用快捷操作", "窗口预览", "预览隐私",
                                "显示器与外观", "文件与暂存", "鼠标操作", "系统与快捷键", "小工具"])
        let toggles = descendants(content).compactMap { $0 as? NSSwitch }
        XCTAssertEqual(toggles.map(\.state), [.off, .off, .on, .on, .on, .off, .off])
        XCTAssertTrue(defaults.persistentDomain(forName: name)?.isEmpty ?? true)
        let keys = ["includePrimaryScreen", "openOnClickedDisplay", "keepWindowsClearOfDock", "showWindowPreviews",
                    MoveUndoDefaults.enabled]
        for (toggle, key) in zip(toggles, keys) {
            let wasOn = toggle.state == .on
            toggle.performClick(nil)
            XCTAssertEqual(defaults.object(forKey: key) as? Bool, !wasOn, key)
        }

        try arrow(NSDownArrowFunctionKey, keyCode: 125)
        let field = try XCTUnwrap(descendants(content).compactMap { $0 as? NSTextField }.first {
            $0.identifier?.rawValue == SettingsSearchStyle.customLimitID
        })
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
        XCTAssertEqual(descendants(content).compactMap { ($0 as? NSSwitch)?.state }, [.on, .on, .off, .off, .off, .off, .off])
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
