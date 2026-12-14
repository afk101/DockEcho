import AppKit
import XCTest
@testable import DockEcho

@MainActor
final class ActiveAppMarkSettingsTests: XCTestCase {
    func testNativePickerPreservesOldAppearanceAcrossReopen() throws {
        _ = NSApplication.shared
        let suite = "DockEcho.ActiveMark." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let display = DisplayPreferences(orientation: .right, tileSize: 56)
        display.save(for: "sample", defaults: defaults)
        let appearance = DockAppearance(theme: .dark, opacity: 0.8, cornerRadius: 14, showsWindowCounts: true)
        appearance.save(defaults: defaults)
        let oldData = defaults.data(forKey: DisplayPreferenceConstants.appearanceKey)

        func visit(reopening: Bool) throws {
            let existing = Set(NSApp.windows)
            let owner = DockEchoSettingsWindow(settings: .isolated(try XCTUnwrap(UserDefaults(suiteName: suite))))
            defer { withExtendedLifetime(owner) {} }
            let window = try XCTUnwrap(NSApp.windows.first { !existing.contains($0) && $0.title == SettingsWindowText.title })
            defer { window.close() }
            window.setContentSize(reopening ? SettingsWindowLayout.minimumSize : SettingsWindowLayout.size)
            window.appearance = NSAppearance(named: reopening ? .darkAqua : .aqua)
            let ui = LaunchGroupUI(window: window)
            ui.settle()
            let sidebar = try XCTUnwrap(ui.controls(NSTableView.self).first)
            sidebar.selectRowIndexes([try XCTUnwrap(SettingsCategory.allCases.firstIndex(of: .displays))],
                                     byExtendingSelection: false)
            ui.settle()
            func picker() throws -> NSPopUpButton {
                try XCTUnwrap(ui.controls(NSPopUpButton.self).first { $0.itemTitles.contains("强调色短线") })
            }
            let control = try picker()
            XCTAssertEqual(control.itemTitles, ["跟随运行点", "短线", "强调色短线"])
            XCTAssertTrue(control.isEnabled)
            XCTAssertTrue(window.makeFirstResponder(control))
            XCTAssertTrue(window.firstResponder === control)
            XCTAssertEqual(control.titleOfSelectedItem, reopening ? "强调色短线" : "跟随运行点")
            XCTAssertEqual(defaults.data(forKey: DisplayPreferenceConstants.appearanceKey), oldData)
            XCTAssertEqual(DockAppearance.load(defaults: defaults), appearance)
            if reopening {
                try ui.choose("跟随运行点")
                XCTAssertEqual(try picker().titleOfSelectedItem, "跟随运行点")
                XCTAssertNil(defaults.object(forKey: ActiveAppMark.key))
            } else {
                try ui.choose("短线")
                XCTAssertEqual(try picker().titleOfSelectedItem, "短线")
                try ui.choose("强调色短线")
                XCTAssertEqual(try picker().titleOfSelectedItem, "强调色短线")
            }
            XCTAssertEqual(DisplayPreferences.load(for: "sample", defaults: defaults), display)
        }

        try visit(reopening: false)
        try visit(reopening: true)
    }

    func testUnknownValueAndResetWithOnlyTheMarkChanged() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("future", forKey: ActiveAppMark.key)
        let model = DisplaySettingsModel(defaults: defaults, displays: [])
        XCTAssertTrue(model.usesDefaultAppearance)
        XCTAssertEqual(defaults.string(forKey: ActiveAppMark.key), "future")
        model.activeAppMark = .line
        XCTAssertFalse(model.usesDefaultAppearance)
        model.resetAppearance()
        XCTAssertTrue(model.usesDefaultAppearance)
        XCTAssertNil(defaults.object(forKey: ActiveAppMark.key))
        model.activeAppMark = .accentLine
        model.editAppearance.theme.wrappedValue = .dark
        model.resetAppearance()
        XCTAssertNil(defaults.object(forKey: ActiveAppMark.key))
        XCTAssertNil(defaults.object(forKey: DisplayPreferenceConstants.appearanceKey))
    }
}
