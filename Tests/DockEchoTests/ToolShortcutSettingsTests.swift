import Carbon.HIToolbox
import SwiftUI
import XCTest
@testable import DockEcho

@MainActor
final class ToolShortcutSettingsTests: XCTestCase {
    private typealias Tools = ToolShortcutSettings

    private func render(_ keys: DockEchoShortcuts, defaults: UserDefaults, compact: Bool) -> LaunchGroupUI {
        _ = NSApplication.shared
        let content = NSHostingView(rootView: ShortcutSettingsGroup(shortcuts: keys)
            .environment(\.settingsSearchPage, .system)
            .defaultAppStorage(defaults)
            .frame(width: compact ? 320 : 540)
            .padding(SettingsWindowLayout.rowInset)
            .background(Color(nsColor: .windowBackgroundColor))
            .transaction { $0.disablesAnimations = true })
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: content.fittingSize),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.contentView = content
        let ui = LaunchGroupUI(window: panel)
        ui.settle()
        return ui
    }

    private func location(_ key: String, in ui: LaunchGroupUI) throws -> SettingsSearchLocation {
        let item = SettingsSearchItem(key: key, category: .system, section: "全局快捷键", title: key,
                                      aliases: "", parent: "tools")
        let markers = ui.controls(SettingsSearchTarget.Marker.self).filter { $0.identifier?.rawValue == item.id }
        XCTAssertEqual(markers.count, 1)
        return try XCTUnwrap(SettingsSearchLocation(item, in: XCTUnwrap(ui.window.contentView)))
    }

    func testRecordSelectAndSuspendWithoutEnablingTheDestination() throws {
        let f = ShortcutFixture()
        let keys = DockEchoShortcuts(defaults: f.defaults, registrar: f.registrar, notifications: f.center) { nil }
        keys.start()
        let ui = render(keys, defaults: f.defaults, compact: true)
        defer { ui.window.close(); keys.stop(); f.cleanUp() }
        XCTAssertFalse(try location(Tools.shortcutKey, in: ui).enabled)
        XCTAssertFalse(try location(Tools.destinationKey, in: ui).enabled)
        f.defaults.set(true, forKey: ToolPreferences.enabledKey)
        ui.settle()
        let record = try XCTUnwrap(location(Tools.shortcutKey, in: ui).control as? ShortcutRecordButton)
        let picker = try XCTUnwrap(location(Tools.destinationKey, in: ui).control as? NSPopUpButton)
        XCTAssertEqual(record.accessibilityLabel(), "打开小工具：录制…")
        picker.menu?.update()
        XCTAssertEqual(picker.titleOfSelectedItem, "顶部")
        XCTAssertTrue(ui.window.makeFirstResponder(picker))
        try ui.choose("声音输出")
        XCTAssertEqual(f.defaults.toolShortcutDestination, .audioOutput)
        XCTAssertNil(f.defaults.object(forKey: ToolPreferences.audioOutputKey))
        record.performClick(nil)
        ui.settle()
        XCTAssertEqual(keys.recording, .openTools)
        XCTAssertFalse(picker.isEnabled)
        let key = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.option, .command],
            timestamp: 0, windowNumber: ui.window.windowNumber, context: nil, characters: "d",
            charactersIgnoringModifiers: "d", isARepeat: false, keyCode: f.first.code))
        XCTAssertTrue(ui.window.performKeyEquivalent(with: key))
        ui.settle()
        XCTAssertEqual(keys.choices[.openTools]?.key, f.first)
        try ui.choose("应用启动器")
        let reader = try XCTUnwrap(UserDefaults(suiteName: f.suite))
        XCTAssertEqual(reader.toolShortcutDestination, .launcher)
        XCTAssertNil(reader.object(forKey: ToolPreferences.launcherKey))
        XCTAssertNil(reader.object(forKey: FocusedWindowMoveDefaults.target))
        f.defaults.set(true, forKey: PreviewPrivacyKeys.presentation)
        ui.settle()
        XCTAssertFalse(try location(Tools.shortcutKey, in: ui).enabled)
        XCTAssertFalse(try location(Tools.destinationKey, in: ui).enabled)
        XCTAssertNil(f.registrar.callbacks[f.first])
        XCTAssertEqual(reader.toolShortcutDestination, .launcher)
    }

    func testSeparateAnchorsLongChordConflictAndAppearances() throws {
        let f = ShortcutFixture()
        f.defaults.set(true, forKey: ToolPreferences.enabledKey)
        let keys = f.makeManager()
        keys.start()
        defer { keys.stop(); f.cleanUp() }
        keys.beginRecording(.openTools)
        keys.finishRecording(ShortcutKey(code: UInt16(kVK_Space), flags: [.command, .option, .control, .shift]))
        f.registrar.rejected[f.first] = .conflict
        keys.beginRecording(.openTools)
        keys.finishRecording(f.first)
        XCTAssertTrue(keys.feedback[.openTools]?.contains("仍使用原快捷键") == true)
        for compact in [true, false] {
            let ui = render(keys, defaults: f.defaults, compact: compact)
            defer { ui.window.close() }
            try ui.choose("应用启动器")
            let recorder = try location(Tools.shortcutKey, in: ui)
            let picker = try location(Tools.destinationKey, in: ui)
            XCTAssertTrue(recorder.enabled && picker.enabled)
            XCTAssertFalse(recorder.row.convert(recorder.row.bounds, to: picker.row).intersects(picker.row.bounds))
            for dark in [false, true] {
                ui.window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                ui.settle()
                let suffix = (compact ? "compact-" : "wide-") + (dark ? "dark" : "light")
                try ui.capture("tool-shortcut-settings-" + suffix)
            }
        }
    }
}
