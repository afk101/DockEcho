import AppKit
import XCTest
@testable import DockEcho

@MainActor
final class ProjectQuickPickSettingsTests: XCTestCase {
    func testProjectsSidebarKeepsTheSwitchAndScopeAcrossReopens() throws {
        _ = NSApplication.shared
        let suite = "DockEcho.QuickPick." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.vsCodeRecentProjectLimit = 15
        for reopened in [false, true] {
            let reader = try XCTUnwrap(UserDefaults(suiteName: suite))
            let existing = NSApp.windows
            let page = DockEchoSettingsWindow(settings: .isolated(reader))
            defer { withExtendedLifetime(page) {} }
            let window = try XCTUnwrap(NSApp.windows.first { !existing.contains($0) && $0.title == SettingsWindowText.title })
            defer { window.close() }
            window.setContentSize(reopened ? SettingsWindowLayout.minimumSize : SettingsWindowLayout.size)
            let ui = LaunchGroupUI(window: window)
            ui.settle()
            let sidebar = try XCTUnwrap(ui.controls(NSTableView.self).first)
            sidebar.selectRowIndexes([try XCTUnwrap(SettingsCategory.allCases.firstIndex(of: .projects))],
                                     byExtendingSelection: false)
            ui.settle()
            let toggle = try XCTUnwrap(ui.controls(NSButton.self).first { $0.title.contains("查找项目…") })
            let scope = try XCTUnwrap(ui.controls(NSSegmentedControl.self).first { $0.label(forSegment: 1) == "仅名称" })
            XCTAssertEqual(scope.label(forSegment: 0), "名称和路径")
            XCTAssertEqual(scope.isEnabled, reopened)
            XCTAssertEqual(scope.selectedSegment, reopened ? 1 : 0)
            XCTAssertEqual(toggle.state, reopened ? .on : .off)
            toggle.performClick(nil)
            ui.settle()
            XCTAssertEqual(scope.isEnabled, !reopened)
            if !reopened {
                scope.selectedSegment = 1
                XCTAssertTrue(scope.sendAction(scope.action, to: scope.target))
                ui.settle()
            }
            XCTAssertEqual(defaults.bool(forKey: "projectQuickPickEnabled"), !reopened)
            XCTAssertTrue(defaults.bool(forKey: "projectQuickPickNameOnly"))
            XCTAssertEqual(defaults.vsCodeRecentProjectLimit, 15)
            XCTAssertNil(defaults.object(forKey: ProjectMenuPreference.pinningKey))
        }
    }
}
