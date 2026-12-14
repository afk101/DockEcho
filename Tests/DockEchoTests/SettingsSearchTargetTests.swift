import AppKit
import XCTest
@testable import DockEcho

@MainActor
final class SettingsSearchTargetTests: XCTestCase {
    func testStaticTargetsInTheActualTenPages() throws {
        _ = NSApplication.shared
        let suite = "DockEcho.Targets." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        for key in [TrayCopyDefaults.enabledKey, LaunchGroupDefaults.enabledKey, ToolPreferences.launcherKey] {
            defaults.set(true, forKey: key)
        }
        XCTAssertTrue(ShelfFolders(enabled: true).save(replacing: ShelfFolders(), in: defaults))
        let settings = DockEchoSettings.isolated(defaults)
        settings.controller.panels.pinSets.setEnabled(true)
        settings.controller.panels.pinSets.create()
        settings.controller.panels.launchGroups.create()
        let existing = Set(NSApp.windows)
        let owner = DockEchoSettingsWindow(settings: settings)
        defer { withExtendedLifetime(owner) {} }
        let window = try XCTUnwrap(NSApp.windows.first { !existing.contains($0) && $0.title == SettingsWindowText.title })
        defer { window.close() }
        let ui = LaunchGroupUI(window: window)
        let content = try XCTUnwrap(window.contentView)
        let table = try XCTUnwrap(ui.controls(NSTableView.self).first)
        window.setContentSize(SettingsWindowLayout.minimumSize)
        // The two concurrent features and custom launch group controls are joined at integration.
        let pending = ["window-pin-shortcut", "launch-group-dock-entry", "launch-group-choice",
                       "current-group", "group-name", "group-resources"]
        var verified = 0
        for (index, page) in SettingsCategory.allCases.enumerated() {
            table.selectRowIndexes([index], byExtendingSelection: false)
            ui.settle()
            for item in SettingsSearchIndex.items where item.category == page && !pending.contains(item.key) {
                guard let location = SettingsSearchLocation(item, in: content) else {
                    XCTFail("Missing: \(item.id) \(item.label)")
                    continue
                }
                XCTAssertGreaterThan(location.row.bounds.height, 0, item.id)
                if item.key == "preview-delay" || item.key == "folder-delay" {
                    XCTAssertEqual(location.enabled, item.key == "preview-delay")
                    XCTAssertEqual(try XCTUnwrap(ui.controls(NSPopUpButton.self).first {
                        $0.convert($0.bounds, to: location.row).intersects(location.row.bounds)
                    }).isEnabled, location.enabled)
                    let highlight = location.reveal()
                    ui.settle()
                    XCTAssertTrue(location.row.visibleRect.contains(NSPoint(x: 10, y: location.row.bounds.midY)))
                    XCTAssertNil(highlight.hitTest(.zero))
                    XCTAssertFalse(highlight.isAccessibilityElement())
                }
                verified += 1
            }
        }
        XCTAssertGreaterThan(verified, 90)
        print("Settings search: \(verified) destinations across ten pages")
    }
}
