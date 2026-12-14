import AppKit
import Carbon.HIToolbox
import XCTest
@testable import DockEcho

@MainActor
final class PinSetShortcutTests: XCTestCase {
    private let first = UInt32(controlKey | optionKey)
    private let second = UInt32(controlKey | shiftKey | cmdKey)
    private let storage = ShortcutConstants.pinModifiersKey

    func testSystemPagePickerConflictsReopenAndOff() throws {
        _ = NSApplication.shared
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        func visit(reopening: Bool) throws {
            let manager = f.makeManager()
            let settings = DockEchoSettings.isolated(f.defaults, shortcuts: manager)
            let host = AppDelegate(settings: settings, notifications: f.center)
            _ = host.startCommands()
            defer { host.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
            let existing = Set(NSApp.windows)
            let owner = DockEchoSettingsWindow(settings: settings)
            defer { withExtendedLifetime(owner) {} }
            let window = try XCTUnwrap(NSApp.windows.first { !existing.contains($0) && $0.title == SettingsWindowText.title })
            defer { window.close() }
            window.setContentSize(SettingsWindowLayout.minimumSize)
            let ui = LaunchGroupUI(window: window)
            ui.settle()
            let sidebar = try XCTUnwrap(ui.controls(NSTableView.self).first)
            let row = try XCTUnwrap(SettingsCategory.allCases.firstIndex(of: .system))
            sidebar.selectRowIndexes([row], byExtendingSelection: false)
            ui.settle()
            func picker() throws -> NSPopUpButton {
                try XCTUnwrap(ui.controls(NSPopUpButton.self).first { $0.itemTitles.contains("⌃⌥ + 1–9") })
            }
            if reopening {
                XCTAssertEqual(try picker().titleOfSelectedItem, "⌃⌥ + 1–9")
                XCTAssertEqual(f.registrar.callbacks.count, 9)
                // The location indicator above global shortcuts also has a “关闭” item.
                let menu = try XCTUnwrap(picker().menu)
                let off = try XCTUnwrap(menu.item(withTitle: "关闭"))
                menu.performActionForItem(at: menu.index(of: off))
                ui.settle()
                XCTAssertNil(manager.pinModifiers)
                XCTAssertTrue(f.registrar.callbacks.isEmpty)
            } else {
                XCTAssertEqual(try picker().titleOfSelectedItem, "关闭")
                XCTAssertFalse(try picker().isEnabled)
                settings.controller.panels.pinSets.setEnabled(true)
                ui.settle()
                XCTAssertTrue(try picker().isEnabled)
                XCTAssertEqual(try picker().numberOfItems, 12)
                XCTAssertTrue(f.registrar.callbacks.isEmpty)
                try ui.choose("⌃⌥ + 1–9")
                XCTAssertEqual(manager.pinModifiers, first)
                let key = try XCTUnwrap(ShortcutKey(code: UInt16(kVK_ANSI_5), modifiers: second))
                f.registrar.rejected[key] = .conflict
                try ui.choose("⌃⇧⌘ + 1–9")
                XCTAssertEqual(try picker().titleOfSelectedItem, "⌃⌥ + 1–9")
                XCTAssertTrue(manager.pinFeedback?.contains("仍使用") == true)
                XCTAssertEqual(f.registrar.callbacks.count, 9)
                try ui.capture("pin-shortcuts-conflict")
            }
        }
        try visit(reopening: false)
        XCTAssertTrue(f.registrar.callbacks.isEmpty)
        try visit(reopening: true)
    }

    func testOptInPhysicalOrderAndRetiredCallbacksAcrossReopenAndProtection() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let sets = PinSetStore(defaults: f.defaults)
        let manager = f.makeManager()
        manager.start(pinSets: sets)
        defer { manager.stop() }
        manager.setPinModifiers(first)
        sets.setEnabled(true)
        XCTAssertNil(manager.pinModifiers)
        XCTAssertEqual(f.registrar.attempts, 0)
        var indices = [Int]()
        let observer = f.center.publisher(for: .dockEchoActivatePinRequested).sink { note in
            indices.append(note.userInfo?[ShortcutConstants.pinIndexKey] as? Int ?? -1)
        }
        defer { observer.cancel() }
        manager.setPinModifiers(first)
        let row = f.registrar.callbacks.sorted { $0.key.label < $1.key.label }
        XCTAssertEqual(row.map { $0.key.label }, (1...9).map { "⌃⌥\($0)" })
        row.forEach { $0.value() }
        XCTAssertEqual(indices, Array(0..<9))
        let two = try XCTUnwrap(row.first { $0.key.label == "⌃⌥2" })
        manager.stop()
        XCTAssertTrue(f.registrar.callbacks.isEmpty)
        manager.start(pinSets: sets)
        XCTAssertEqual(manager.pinModifiers, first)
        XCTAssertEqual(f.registrar.callbacks.count, 9)
        two.value()
        let current = try XCTUnwrap(f.registrar.callbacks[two.key])
        f.defaults.set(true, forKey: PreviewPrivacyKeys.presentation)
        current()
        XCTAssertTrue(f.registrar.callbacks.isEmpty)
        f.defaults.set(false, forKey: PreviewPrivacyKeys.presentation)
        manager.refreshAvailability()
        current()
        XCTAssertEqual(indices.count, 9)
        try XCTUnwrap(f.registrar.callbacks[two.key])()
        XCTAssertEqual(indices.last, 1)
        sets.setEnabled(false)
        XCTAssertTrue(f.registrar.callbacks.isEmpty)
        XCTAssertEqual(f.defaults.object(forKey: storage) as? UInt32, first)
        sets.setEnabled(true)
        XCTAssertEqual(f.registrar.callbacks.count, 9)
        manager.setPinModifiers(nil)
        XCTAssertTrue(f.registrar.callbacks.isEmpty)
        XCTAssertNil(f.defaults.object(forKey: storage))
        manager.stop()
        manager.start(pinSets: sets)
        XCTAssertTrue(f.registrar.callbacks.isEmpty)
    }

    func testMiddleConflictRollsBackAllNineAndNeverDisplacesAnExistingAction() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let sets = PinSetStore(defaults: f.defaults)
        sets.setEnabled(true)
        let manager = f.makeManager()
        manager.start(pinSets: sets)
        defer { manager.stop() }
        let occupied = try XCTUnwrap(ShortcutKey(code: UInt16(kVK_ANSI_5), modifiers: second))
        let old = try XCTUnwrap(ShortcutKey(code: UInt16(kVK_ANSI_2), modifiers: first))
        var received = 0
        let observer = f.center.publisher(for: .dockEchoActivatePinRequested).sink { _ in received += 1 }
        defer { observer.cancel() }
        manager.setPinModifiers(first)
        let originalKeys = Set(f.registrar.callbacks.keys)
        let fire = try XCTUnwrap(f.registrar.callbacks[old])
        for reason in [ShortcutRegistrationError.conflict, .unavailable] {
            f.registrar.rejected[occupied] = reason
            let before = f.registrar.attempts
            manager.setPinModifiers(second)
            XCTAssertEqual(f.registrar.attempts - before, 5)
            XCTAssertEqual(Set(f.registrar.callbacks.keys), originalKeys)
            XCTAssertEqual(f.defaults.object(forKey: storage) as? UInt32, first)
            XCTAssertEqual(manager.pinModifiers, first)
            XCTAssertTrue(manager.pinFeedback?.contains("仍使用") == true)
            fire()
        }
        XCTAssertEqual(received, 2)
        f.registrar.rejected[occupied] = nil
        manager.beginRecording(.toggleCopies)
        manager.finishRecording(occupied)
        manager.setPinModifiers(second)
        XCTAssertEqual(Set(f.registrar.callbacks.keys), originalKeys.union([occupied]))
        manager.beginRecording(.toggleCopies)
        fire()
        XCTAssertEqual(received, 2, "Recording a pin chord must not launch its app")
        XCTAssertEqual(manager.choices[.toggleCopies]?.key, occupied)
        XCTAssertTrue(manager.feedback[.toggleCopies]?.contains("占用") == true)
        XCTAssertEqual(manager.importChoice(ShortcutPreference(key: old, enabled: true), for: .toggleCopies) { true },
                       .conflict)
        manager.delete(.toggleCopies)
        manager.setPinModifiers(second)
        XCTAssertNil(manager.pinFeedback)
        XCTAssertEqual(f.registrar.callbacks.count, 9)
        XCTAssertTrue(originalKeys.isDisjoint(with: f.registrar.callbacks.keys))
        fire()
        XCTAssertEqual(received, 2)
        try XCTUnwrap(f.registrar.callbacks[occupied])()
        XCTAssertEqual(received, 3)
    }

    func testCorruptModifiersAndConflictOnRestoreNeverLeaveAPartialRow() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let sets = PinSetStore(defaults: f.defaults)
        sets.setEnabled(true)
        let manager = f.makeManager()
        let masks = ShortcutConstants.pinModifierChoices
        XCTAssertEqual(Set(masks).count, 11)
        XCTAssertTrue(masks.allSatisfy { ShortcutKey(code: UInt16(kVK_ANSI_1), modifiers: $0) != nil })
        for mask in [0, UInt32(cmdKey), UInt32.max] {
            f.defaults.set(mask, forKey: storage)
            manager.start(pinSets: sets)
            XCTAssertNil(manager.pinModifiers)
            XCTAssertEqual(f.registrar.attempts, 0)
            manager.stop()
        }
        f.defaults.set(first, forKey: storage)
        let last = try XCTUnwrap(ShortcutKey(code: UInt16(kVK_ANSI_9), modifiers: first))
        f.registrar.rejected[last] = .conflict
        manager.start(pinSets: sets)
        defer { manager.stop() }
        XCTAssertTrue(f.registrar.callbacks.isEmpty)
        XCTAssertTrue(manager.pinFeedback?.contains("未生效") == true)
        XCTAssertEqual(manager.pinModifiers, first)
        XCTAssertEqual(f.defaults.object(forKey: storage) as? UInt32, first)
    }

    func testSameChordRoutesAtPressThroughAppCommandsToTwoDifferentCopies() throws {
        let f = try OverlapFixture()
        let apps = ToolApplications()
        defer { f.close(); apps.clean() }
        let registrar = TestShortcutRegistrar()
        let center = NotificationCenter()
        var pointer: CGDirectDisplayID?
        let manager = DockEchoShortcuts(defaults: f.defaults, registrar: registrar, notifications: center) { pointer }
        let settings = DockEchoSettings.isolated(f.defaults, shortcuts: manager, privacy: f.privacy, controller: f.host)
        let host = AppDelegate(settings: settings, notifications: center)
        _ = host.startCommands()
        defer { host.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
        let sets = f.host.panels.pinSets
        sets.setEnabled(true)
        let common = try apps.make("Common", identifier: "test.common")
        let a = try apps.make("A", identifier: "test.a"), b = try apps.make("B", identifier: "test.b")
        for (screen, url) in [(f.main, a), (f.left, b)] {
            sets.create()
            let id = try XCTUnwrap(sets.active?.id)
            sets.add(common, to: id)
            sets.add(url, to: id)
            f.save(DisplayPreferences(pinSetID: id), screen)
        }
        var opened = [URL]()
        f.host.activateItem = { item, _ in opened.append(item.url) }
        manager.setPinModifiers(first)
        let key = try XCTUnwrap(ShortcutKey(code: UInt16(kVK_ANSI_2), modifiers: first))
        let press = try XCTUnwrap(registrar.callbacks[key])
        for id in [nil, 0, ScreenGeometry.displayID(f.main), ScreenGeometry.displayID(f.left), ScreenGeometry.displayID(f.right)] {
            pointer = id
            press()
        }
        XCTAssertEqual(opened, [a, b])
        pointer = ScreenGeometry.displayID(f.main)
        f.save(DisplayPreferences(), f.main)
        press()
        f.privacy.presentationProtected = true
        XCTAssertTrue(registrar.callbacks.isEmpty)
        press()
        f.privacy.presentationProtected = false
        press()
        XCTAssertEqual(opened, [a, b, b])
        XCTAssertEqual(registrar.callbacks.count, 9)
    }
}
