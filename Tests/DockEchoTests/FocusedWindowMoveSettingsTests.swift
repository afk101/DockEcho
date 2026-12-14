import SwiftUI
import Carbon.HIToolbox
import XCTest
@testable import DockEcho

@MainActor
final class FocusedWindowMoveSettingsTests: XCTestCase {
    private typealias Move = FocusedWindowMoveDefaults

    private func render(_ keys: DockEchoShortcuts, defaults: UserDefaults, compact: Bool, dark: Bool) -> LaunchGroupUI {
        _ = NSApplication.shared
        let content = NSHostingView(rootView: ShortcutSettingsGroup(shortcuts: keys)
            .environment(\.settingsSearchPage, .system)
            .defaultAppStorage(defaults)
            .frame(width: compact ? 320 : 540)
            .padding(SettingsWindowLayout.rowInset)
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, dark ? .dark : .light)
            .transaction { $0.disablesAnimations = true })
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: content.fittingSize),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        panel.contentView = content
        let ui = LaunchGroupUI(window: panel)
        ui.settle()
        return ui
    }

    private func location(_ key: String, in ui: LaunchGroupUI) throws -> SettingsSearchLocation {
        let item = SettingsSearchItem(key: key, category: .system, section: "全局快捷键", title: key,
                                      aliases: "", parent: nil)
        let markers = ui.controls(SettingsSearchTarget.Marker.self).filter { $0.identifier?.rawValue == item.id }
        XCTAssertEqual(markers.count, 1, key)
        return try XCTUnwrap(SettingsSearchLocation(item, in: XCTUnwrap(ui.window.contentView)))
    }

    func testRecorderKeyboardAndNativePickersPersistWithoutSearchOrMigration() throws {
        let f = ShortcutFixture(), action = ShortcutAction.moveFocusedWindow
        let keys = DockEchoShortcuts(defaults: f.defaults, registrar: f.registrar, notifications: f.center) { nil }
        keys.start()
        let ui = render(keys, defaults: f.defaults, compact: true, dark: false)
        defer { ui.window.close(); keys.stop(); f.cleanUp() }
        let record = try XCTUnwrap(location(Move.shortcutKey, in: ui).control as? ShortcutRecordButton)
        XCTAssertTrue(record.acceptsFirstResponder)
        XCTAssertEqual(record.accessibilityLabel(), "移动当前窗口：录制…")
        let target = try XCTUnwrap(location(Move.targetKey, in: ui).control as? NSPopUpButton)
        let fit = try XCTUnwrap(location(Move.fitKey, in: ui).control as? NSPopUpButton)
        target.menu?.update()
        fit.menu?.update()
        XCTAssertEqual(target.titleOfSelectedItem, "下一屏")
        XCTAssertEqual(fit.titleOfSelectedItem, "跳过")
        XCTAssertTrue(target.acceptsFirstResponder && fit.acceptsFirstResponder)
        XCTAssertTrue(ui.window.makeFirstResponder(target))
        XCTAssertTrue(ui.window.makeFirstResponder(fit))
        try ui.choose("指针所在屏")
        try ui.choose("必要时缩小")
        let reader = try XCTUnwrap(UserDefaults(suiteName: f.suite))
        XCTAssertEqual(reader.focusedWindowTarget, .pointer)
        XCTAssertTrue(reader.focusedWindowShrink)
        XCTAssertFalse(reader.windowSearchMoveHere)
        XCTAssertNil(keys.choices[action])
        func key(_ code: UInt16, flags: NSEvent.ModifierFlags = [], repeatKey: Bool = false) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                windowNumber: ui.window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "",
                isARepeat: repeatKey, keyCode: code))
        }
        record.performClick(nil)
        ui.settle()
        XCTAssertFalse(target.isEnabled || fit.isEnabled)
        record.keyDown(with: try key(f.first.code, flags: [.option, .command], repeatKey: true))
        XCTAssertEqual(keys.recording, action)
        record.keyDown(with: try key(UInt16(kVK_Escape)))
        XCTAssertNil(keys.recording)
        XCTAssertNil(keys.choices[action])
        record.performClick(nil)
        XCTAssertTrue(record.performKeyEquivalent(with: try key(f.first.code, flags: [.option, .command])))
        ui.settle()
        XCTAssertEqual(keys.choices[action]?.key, f.first)
        XCTAssertTrue(try location(Move.shortcutKey, in: ui).enabled)
        let rebind = try XCTUnwrap(ui.controls(ShortcutRecordButton.self).first { $0.command == action })
        XCTAssertEqual(rebind.accessibilityLabel(), "移动当前窗口：重新录制…")
        f.defaults.set(true, forKey: PreviewPrivacyKeys.paused)
        ui.settle()
        XCTAssertFalse(try location(Move.shortcutKey, in: ui).enabled)
        XCTAssertNil(f.registrar.callbacks[f.first])
        XCTAssertEqual(keys.choices[action]?.key, f.first)
    }

    func testLightDarkNarrowWideWithLongestShortcutAndConflict() throws {
        let f = ShortcutFixture(), keys = f.makeManager()
        keys.start()
        defer { keys.stop(); f.cleanUp() }
        for dark in [false, true] {
            for compact in [false, true] {
                let action = ShortcutAction.moveFocusedWindow
                keys.delete(action)
                f.defaults.set(false, forKey: FocusedWindowMoveDefaults.shrink)
                f.defaults.set(FocusedWindowTarget.next.rawValue, forKey: FocusedWindowMoveDefaults.target)
                let ui = render(keys, defaults: f.defaults, compact: compact, dark: dark)
                defer { ui.window.close() }
                let name = "focused-" + (dark ? "dark" : "light") + (compact ? "-narrow" : "-wide")
                try ui.capture(name)
                try ui.choose("指针所在屏")
                try ui.choose("必要时缩小")
                keys.beginRecording(action)
                keys.finishRecording(ShortcutKey(code: UInt16(kVK_Space), flags: [.command, .option, .control, .shift]))
                f.registrar.rejected[f.first] = .conflict
                keys.beginRecording(action)
                keys.finishRecording(f.first)
                ui.settle()
                ui.window.setContentSize(try XCTUnwrap(ui.window.contentView).fittingSize)
                ui.settle()
                XCTAssertEqual(keys.choices[action]?.key.label, "⌃⌥⇧⌘空格")
                XCTAssertTrue(keys.feedback[action]?.contains("仍使用原快捷键") == true)
                let rows = try [Move.shortcutKey, Move.targetKey, Move.fitKey].map { try location($0, in: ui).row }
                let frames = rows.map { $0.convert($0.bounds, to: ui.window.contentView) }
                XCTAssertFalse(frames[0].intersects(frames[1]) || frames[1].intersects(frames[2]))
                try ui.capture(name + "-long")
            }
        }
    }
}
