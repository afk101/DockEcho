import AppKit
import Carbon.HIToolbox
import Combine
import XCTest
@testable import DockEcho

@MainActor
final class WindowPinShortcutTests: XCTestCase {
    func testSettingsRecorderFollowsFeatureAndCancelsWithoutChangingTheChord() throws {
        _ = NSApplication.shared
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let keys = DockEchoShortcuts(defaults: f.defaults, registrar: f.registrar, notifications: f.center) { nil }
        keys.start()
        defer { keys.stop() }
        let existing = Set(NSApp.windows)
        let owner = DockEchoSettingsWindow(settings: .isolated(f.defaults, shortcuts: keys))
        defer { withExtendedLifetime(owner) {} }
        let window = try XCTUnwrap(NSApp.windows.first { !existing.contains($0) && $0.title == SettingsWindowText.title })
        defer { window.close() }
        window.setContentSize(SettingsWindowLayout.minimumSize)
        let ui = LaunchGroupUI(window: window)
        ui.settle()
        let sidebar = try XCTUnwrap(ui.controls(NSTableView.self).first)
        let page = try XCTUnwrap(SettingsCategory.allCases.firstIndex(of: .system))
        sidebar.selectRowIndexes([page], byExtendingSelection: false)
        func recorder() -> ShortcutRecordButton? {
            ui.settle()
            return ui.controls(ShortcutRecordButton.self).first { $0.command == .openWindowPins }
        }
        func key(_ code: UInt16, flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "",
                isARepeat: false, keyCode: code))
        }
        XCTAssertNil(recorder())
        f.defaults.set(true, forKey: WindowPinDefaults.enabled)
        let button = try XCTUnwrap(recorder())
        XCTAssertEqual(button.accessibilityLabel(), "固定窗口：录制…")
        button.performClick(nil)
        XCTAssertEqual(keys.recording, .openWindowPins)
        XCTAssertTrue(window.performKeyEquivalent(with: try key(f.first.code, flags: [.command, .option])))
        let rebind = try XCTUnwrap(recorder())
        XCTAssertEqual(rebind.title, "重新录制…")
        rebind.performClick(nil)
        rebind.keyDown(with: try key(UInt16(kVK_Escape)))
        XCTAssertNil(keys.recording)
        f.defaults.set(true, forKey: PreviewPrivacyKeys.presentation)
        // Protection switches settings to Privacy. Revisit System before checking its controls.
        sidebar.selectRowIndexes([page], byExtendingSelection: false)
        XCTAssertNil(recorder())
        XCTAssertTrue(f.registrar.callbacks.isEmpty)
        f.defaults.set(false, forKey: PreviewPrivacyKeys.presentation)
        XCTAssertTrue(try XCTUnwrap(recorder()).isEnabled)
        XCTAssertEqual(keys.choices[.openWindowPins]?.key, f.first)
        XCTAssertNotNil(f.registrar.callbacks[f.first])
    }

    func testCommandsOpenExistingListAndFocusTheExactRemoteTwin() throws {
        let host = try PinHost()
        let f = ShortcutFixture()
        defer { host.stop(); f.cleanUp() }
        let keys = DockEchoShortcuts(defaults: host.defaults, registrar: f.registrar, notifications: f.center) { f.display }
        let settings = DockEchoSettings.isolated(host.defaults, shortcuts: keys, privacy: host.privacy)
        let app = AppDelegate(settings: settings, notifications: f.center, windowPins: host.controller)
        let menu = app.startCommands()
        defer { app.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
        settings.previews.windowPinsOnCopies = false
        try host.save(0, name: "")
        try host.save(1, name: "")
        keys.beginRecording(.openWindowPins)
        keys.finishRecording(f.first)
        let press = try XCTUnwrap(f.registrar.callbacks[f.first])
        f.display = .max
        press()
        XCTAssertNil(host.controller.panel)
        f.display = ScreenGeometry.displayID(host.screen)
        press()
        let list = try host.loaded()
        XCTAssertEqual(list.rows.map(\.result.window.title), ["同名标题", "同名标题"])
        try list.press(kVK_DownArrow)
        try list.press(kVK_Return)
        host.wait { host.focused.count == 1 }
        XCTAssertTrue(CFEqual(try XCTUnwrap(host.focused.first).element, host.windows.elements[1]))

        let item = try XCTUnwrap(menu.item(withTitle: WindowPinDefaults.menuTitle))
        menu.performActionForItem(at: menu.index(of: item))
        XCTAssertEqual(try host.loaded().rows.map(\.pin.id), host.controller.pins.entries.map(\.id))
        host.privacy.presentationProtected = true
        XCTAssertNil(host.controller.panel)
        XCTAssertTrue(f.registrar.callbacks.isEmpty)
        press()
        XCTAssertNil(host.controller.panel)
        host.privacy.presentationProtected = false
        try XCTUnwrap(f.registrar.callbacks[f.first])()
        XCTAssertEqual(try host.loaded().rows.count, 2)
        settings.previews.windowPinsEnabled = false
        XCTAssertNil(host.controller.panel)
        XCTAssertTrue(host.controller.pins.entries.isEmpty)
        XCTAssertTrue(f.registrar.callbacks.isEmpty)
    }

    func testOptInConflictAndLocalOnlyPreferenceAcrossRestart() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let action = ShortcutAction.openWindowPins
        XCTAssertEqual(action.rawValue, "shortcutOpenWindowPins")
        let keys = f.makeManager()
        keys.start()
        defer { keys.stop() }
        XCTAssertFalse(keys.canRecord(action))
        f.defaults.set(true, forKey: WindowPinDefaults.enabled)
        keys.refreshAvailability()
        XCTAssertTrue(keys.canRecord(action))
        XCTAssertTrue(keys.choices.isEmpty)
        XCTAssertEqual(f.registrar.attempts, 0)

        keys.beginRecording(.toggleCopies)
        keys.finishRecording(f.first)
        keys.beginRecording(action)
        keys.finishRecording(f.second)
        let saved = try XCTUnwrap(f.defaults.data(forKey: action.rawValue))
        keys.beginRecording(action)
        try XCTUnwrap(f.registrar.callbacks[f.first])()
        XCTAssertTrue(keys.feedback[action]?.contains("仍使用原快捷键") == true)
        XCTAssertEqual(f.defaults.data(forKey: action.rawValue), saved)
        XCTAssertEqual(Set(f.registrar.callbacks.keys), [f.first, f.second])
        XCTAssertFalse(SettingsArchive(defaults: f.defaults).items.map(\.id).contains(action.rawValue))
        let archive = Data(#"["DockEcho",1,[["shortcutOpenWindowPins",2,2304,true]]]"#.utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(SettingsArchive.self, from: archive)) {
            XCTAssertEqual($0 as? TransferError, .field)
        }

        keys.stop()
        let reopened = f.makeManager()
        reopened.start()
        defer { reopened.stop() }
        XCTAssertEqual(reopened.choices[action]?.key, f.second)
        XCTAssertNotNil(f.registrar.callbacks[f.second])
        reopened.setEnabled(false, for: action)
        reopened.stop()
        reopened.start()
        XCTAssertEqual(reopened.choices[action]?.enabled, false)
        XCTAssertNil(f.registrar.callbacks[f.second])
        XCTAssertNotNil(f.registrar.callbacks[f.first])
    }

    func testPointerAtPressAndReleaseDuringFeatureOrPrivacyChanges() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let action = ShortcutAction.openWindowPins
        f.defaults.set(true, forKey: WindowPinDefaults.enabled)
        f.defaults.set(false, forKey: WindowPinDefaults.onCopies)
        let keys = f.makeManager()
        keys.start()
        defer { keys.stop() }
        keys.beginRecording(action)
        keys.finishRecording(f.first)
        var displays = [CGDirectDisplayID]()
        let observer = f.center.publisher(for: .dockEchoOpenWindowPinsRequested).sink { note in
            if let display = note.userInfo?[ShortcutConstants.displayIDKey] as? CGDirectDisplayID {
                displays.append(display)
            }
        }
        defer { observer.cancel() }
        let open = try XCTUnwrap(f.registrar.callbacks[f.first])
        open()
        f.display = nil
        open()
        f.display = 0
        open()
        f.display = 31
        open()
        XCTAssertEqual(displays, [12, 31])

        for (setting, disabled) in [(WindowPinDefaults.enabled, false), (PreviewPrivacyKeys.presentation, true)] {
            let stale = try XCTUnwrap(f.registrar.callbacks[f.first])
            keys.beginRecording(action)
            f.defaults.set(disabled, forKey: setting)
            stale() // Recheck even before the defaults observer fires.
            XCTAssertNil(keys.recording)
            XCTAssertFalse(keys.canRecord(action))
            XCTAssertNil(f.registrar.callbacks[f.first])
            f.defaults.set(!disabled, forKey: setting)
            keys.refreshAvailability()
            stale()
            XCTAssertEqual(displays, [12, 31])
        }
        try XCTUnwrap(f.registrar.callbacks[f.first])()
        XCTAssertEqual(displays, [12, 31, 31])

        f.defaults.set(true, forKey: PreviewPrivacyKeys.presentation)
        keys.refreshAvailability()
        f.registrar.rejected[f.first] = .conflict
        f.defaults.set(false, forKey: PreviewPrivacyKeys.presentation)
        keys.refreshAvailability()
        XCTAssertNil(f.registrar.callbacks[f.first])
        XCTAssertEqual(keys.choices[action]?.key, f.first)
        XCTAssertTrue(keys.feedback[action]?.contains("未生效") == true)
    }
}
