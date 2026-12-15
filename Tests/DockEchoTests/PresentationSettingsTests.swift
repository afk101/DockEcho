import AppKit
import XCTest
@testable import DockEcho

@MainActor final class PresentationSettingsTests: XCTestCase {
    private let appID = "org.example.保密项目731"
    private let group = "保密组-731"

    private func withWindow(_ settings: DockEchoSettings, test: (LaunchGroupUI, NSTableView) throws -> Void) throws {
        _ = NSApplication.shared
        let existing = NSApp.windows
        let owner = DockEchoSettingsWindow(settings: settings)
        defer { withExtendedLifetime(owner) {} }
        let window = try XCTUnwrap(NSApp.windows.first {
            !existing.contains($0) && $0.title == SettingsWindowText.title
        })
        defer { window.close() }
        let ui = LaunchGroupUI(window: window)
        ui.settle()
        try test(ui, XCTUnwrap(ui.controls(NSTableView.self).first))
        XCTAssertFalse(window.isVisible)
    }

    private func capture(_ ui: LaunchGroupUI, compact: Bool) throws {
        let window = ui.window
        window.appearance = NSAppearance(named: compact ? .darkAqua : .aqua)
        window.setContentSize(compact ? SettingsWindowLayout.minimumSize : SettingsWindowLayout.size)
        ui.settle()
        let view = try XCTUnwrap(window.contentView)
        let button = try XCTUnwrap(ui.controls(NSSwitch.self).first)
        XCTAssertTrue(view.bounds.contains(button.convert(button.bounds, to: view)))
        guard ProcessInfo.processInfo.environment["DOCKECHO_CAPTURE_PRESENTATION"] == "1" else { return }
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(".build/presentation-7657198228")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: folder.appendingPathComponent(compact ? "protected-dark.png" : "protected-light.png"))
    }

    func testMenuDetachesActiveEditorMasksPagesAndRequiresExplicitReveal() throws {
        _ = NSApplication.shared
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        f.defaults.set(true, forKey: LaunchGroupDefaults.enabledKey)
        let settings = DockEchoSettings.isolated(f.defaults)
        let store = settings.controller.panels.launchGroups
        store.create()
        XCTAssertTrue(store.rename(try XCTUnwrap(store.selected?.id), to: group))
        let catalog = try XCTUnwrap(f.defaults.data(forKey: LaunchGroupDefaults.catalogKey))
        let privacy = settings.privacy
        privacy.excludeApp(appID, true)
        privacy.excludeDisplay("SAMPLE", true)
        privacy.hideMirrors = true
        let rules = privacy.rules
        let host = settings.isolatedHost().app
        defer { host.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
        let menu = host.startCommands()
        let command = try XCTUnwrap(menu.item(withTitle: "演示保护"))
        try withWindow(settings) { ui, sidebar in
            func row(_ page: SettingsCategory) -> Int { SettingsCategory.allCases.firstIndex(of: page)! }
            @MainActor func choose(_ page: SettingsCategory) {
                sidebar.selectRowIndexes([row(page)], byExtendingSelection: false)
                ui.settle()
            }
            let window = ui.window
            XCTAssertTrue(window.makeFirstResponder(sidebar))
            let down = String(try XCTUnwrap(UnicodeScalar(NSDownArrowFunctionKey)))
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.function, .numericPad],
                timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: down,
                charactersIgnoringModifiers: down, isARepeat: false, keyCode: 125))
            window.sendEvent(event)
            ui.settle()
            XCTAssertEqual(sidebar.selectedRow, row(.projects))
            let field = try XCTUnwrap(ui.controls(NSTextField.self).first { $0.isEditable && $0.stringValue == group })
            let picker = try XCTUnwrap(ui.controls(NSPopUpButton.self).first { $0.titleOfSelectedItem == group })
            XCTAssertTrue(window.makeFirstResponder(field))
            let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
            editor.insertText("未保存-731", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
            menu.performActionForItem(at: menu.index(of: command))
            XCTAssertEqual(sidebar.selectedRow, row(.privacy))
            XCTAssertNil(picker.window)
            XCTAssertNil(field.window)
            XCTAssertFalse(window.firstResponder === editor)
            ui.settle()
            XCTAssertEqual(ui.controls(NSSwitch.self).map(\.state), [.on])
            XCTAssertEqual(f.defaults.data(forKey: LaunchGroupDefaults.catalogKey), catalog)
            for compact in [false, true] { try capture(ui, compact: compact) }
            for page in [SettingsCategory.projects, .tools, .displays] {
                choose(page)
                XCTAssertTrue(ui.controls(NSPopUpButton.self).isEmpty)
                XCTAssertTrue(ui.controls(NSSwitch.self).isEmpty)
                try ui.click("预览隐私…")
                XCTAssertEqual(sidebar.selectedRow, row(.privacy))
            }
            let toggle = try XCTUnwrap(ui.controls(NSSwitch.self).first)
            toggle.performClick(nil)
            ui.settle()
            XCTAssertEqual(command.state, .off)
            XCTAssertEqual(privacy.rules, rules)
            XCTAssertFalse(privacy.policy().allowsPanel(on: "SAMPLE"))
            XCTAssertFalse(ui.controls(NSPopUpButton.self).contains { $0.itemTitles.contains("完全排除") })
            try ui.click("查看应用和显示器限制")
            XCTAssertTrue(ui.controls(NSPopUpButton.self).contains { $0.titleOfSelectedItem == "完全排除" })
            choose(.projects)
            XCTAssertTrue(ui.controls(NSPopUpButton.self).contains { $0.titleOfSelectedItem == group })
            privacy.presentationProtected = true
            choose(.tools)
            privacy.presentationProtected = false
            XCTAssertEqual(sidebar.selectedRow, row(.general))
            XCTAssertEqual(f.defaults.data(forKey: LaunchGroupDefaults.catalogKey), catalog)
        }
    }

    func testKeyboardPathAndImmediateExitDoNotReconstructPrivateRows() throws {
        _ = NSApplication.shared
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let settings = DockEchoSettings.isolated(f.defaults)
        settings.privacy.setAppMode(.titlesOnly, for: appID)
        try withWindow(settings) { ui, sidebar in
            let index = try XCTUnwrap(SettingsCategory.allCases.firstIndex(of: .privacy))
            XCTAssertTrue(ui.window.makeFirstResponder(sidebar))
            let down = String(try XCTUnwrap(UnicodeScalar(NSDownArrowFunctionKey)))
            for _ in 0..<index {
                let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
                    modifierFlags: [.function, .numericPad], timestamp: 0, windowNumber: ui.window.windowNumber,
                    context: nil, characters: down, charactersIgnoringModifiers: down, isARepeat: false, keyCode: 125))
                ui.window.sendEvent(event)
            }
            ui.settle()
            XCTAssertEqual(sidebar.selectedRow, index)
            let toggle = try XCTUnwrap(ui.controls(NSSwitch.self).first)
            XCTAssertTrue(toggle.isEnabled)
            XCTAssertTrue(ui.controls(NSPopUpButton.self).contains { $0.titleOfSelectedItem == "仅图标和标题" })
            toggle.performClick(nil)
            XCTAssertTrue(settings.privacy.presentationProtected)
            // Exit before the replacement hosting view has had a single run-loop turn.
            settings.privacy.presentationProtected = false
            ui.settle()
            XCTAssertFalse(ui.controls(NSPopUpButton.self).contains { $0.titleOfSelectedItem == "仅图标和标题" })
            XCTAssertTrue(ui.controls(NSButton.self).contains { $0.title == "查看应用和显示器限制" })
        }
    }

    /// With no variables, reconstruct the entire command/settings host on a fresh defaults instance.
    /// The evidence script can also split the same scenario across two independent XCTest processes.
    func testRelaunchReopensProtectedAndRetainsRestrictions() throws {
        _ = NSApplication.shared
        let env = ProcessInfo.processInfo.environment
        let scenario = env["DOCKECHO_PRESENTATION_RESTART"]
        let id = env["DOCKECHO_PRESENTATION_SUITE"].flatMap(UUID.init(uuidString:)) ?? UUID()
        let suite = "DockEcho.PresentationTests." + id.uuidString
        if scenario != "read" {
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            let settings = DockEchoSettings.isolated(defaults)
            XCTAssertFalse(settings.privacy.presentationProtected)
            settings.privacy.excludeApp(appID, true)
            settings.privacy.excludeDisplay("SAMPLE", true)
            settings.privacy.paused = true
            settings.privacy.presentationProtected = true
            XCTAssertTrue(defaults.synchronize())
        }
        if scenario == "write" { return }
        let reopened = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { reopened.removePersistentDomain(forName: suite) }
        let settings = DockEchoSettings.isolated(reopened)
        let host = settings.isolatedHost().app
        defer { host.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
        let menu = host.startCommands()
        XCTAssertEqual(menu.item(withTitle: "演示保护")?.state, .on)
        try withWindow(settings) { ui, sidebar in
            XCTAssertEqual(sidebar.selectedRow, SettingsCategory.allCases.firstIndex(of: .privacy))
            XCTAssertEqual(ui.controls(NSSwitch.self).map(\.state), [.on])
            XCTAssertFalse(ui.controls(NSPopUpButton.self).contains { $0.itemTitles.contains("完全排除") })
            settings.privacy.presentationProtected = false
            ui.settle()
            XCTAssertTrue(settings.privacy.paused)
            XCTAssertEqual(settings.privacy.rules.excludedApps, [appID])
            XCTAssertEqual(settings.privacy.rules.excludedDisplays, ["SAMPLE"])
            XCTAssertFalse(ui.controls(NSPopUpButton.self).contains { $0.itemTitles.contains("完全排除") })
        }
    }
}
