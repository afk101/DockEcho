import AppKit
import XCTest
@testable import DockEcho

@MainActor
final class MenuSearchEntryTests: XCTestCase {
    func testIndependentApplicationSettingAndMenuSurviveReopening() throws {
        _ = NSApplication.shared
        let env = ProcessInfo.processInfo.environment
        let phase = env["DOCKECHO_MENU_PHASE"]
        let id = env["DOCKECHO_MENU_SUITE"].flatMap(UUID.init(uuidString:)) ?? UUID()
        let suite = "DockEcho.MenuSearch." + id.uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { if phase != "write" { defaults.removePersistentDomain(forName: suite) } }
        let settings = DockEchoSettings.isolated(defaults)
        let delegate = settings.isolatedHost().app
        defer { delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
        let menu = delegate.startCommands()
        let row = try XCTUnwrap(menu.item(withTitle: "搜索菜单命令…"))
        XCTAssertEqual(row.isHidden, phase != "read")
        XCTAssertTrue(row.keyEquivalent.isEmpty)
        for reopened in phase == "read" ? [true] : [false, true] {
            let existing = NSApp.windows
            let page = DockEchoSettingsWindow(settings: settings)
            defer { withExtendedLifetime(page) {} }
            let window = try XCTUnwrap(NSApp.windows.first { !existing.contains($0) && $0.title == SettingsWindowText.title })
            defer { window.close() }
            window.setContentSize(reopened ? SettingsWindowLayout.minimumSize : SettingsWindowLayout.size)
            let ui = LaunchGroupUI(window: window)
            ui.settle()
            let sidebar = try XCTUnwrap(ui.controls(NSTableView.self).first)
            let index = try XCTUnwrap(SettingsCategory.allCases.firstIndex(of: .applications))
            sidebar.selectRowIndexes([index], byExtendingSelection: false)
            ui.settle()
            let toggles = ui.controls(NSSwitch.self).sorted {
                $0.convert($0.bounds, to: nil).midY > $1.convert($1.bounds, to: nil).midY
            }
            XCTAssertEqual(toggles.map(\.state), [.off, .off, reopened ? .on : .off])
            let control = try XCTUnwrap(toggles.last)
            XCTAssertTrue(control.isEnabled)
            if !reopened { control.performClick(nil); ui.settle() }
            XCTAssertFalse(row.isHidden)
            XCTAssertTrue(try XCTUnwrap(UserDefaults(suiteName: suite)).menuSearchEnabled)
            let view = try XCTUnwrap(window.contentView)
            control.scrollToVisible(control.bounds)
            ui.settle()
            XCTAssertTrue(view.bounds.contains(control.convert(control.bounds, to: view)))
            try drawMenuView(view, name: reopened ? "settings-dark" : "settings-light", dark: reopened)
            XCTAssertTrue(defaults.synchronize())
            if phase == "write" { return }
            if reopened { control.performClick(nil); ui.settle() }
        }
        XCTAssertTrue(row.isHidden)
        XCTAssertFalse(defaults.menuSearchEnabled)
        XCTAssertFalse(defaults.bool(forKey: AppShortcutConstants.enabledKey))
        XCTAssertFalse(defaults.bool(forKey: AppShortcutConstants.profilesKey))
        XCTAssertFalse(defaults.windowSearchEnabled)
    }
}
