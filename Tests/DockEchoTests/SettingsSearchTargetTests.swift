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
        for key in [TrayCopyDefaults.enabledKey, LaunchGroupDefaults.enabledKey, LaunchGroupDock.enabledKey,
                    ToolPreferences.launcherKey, WindowPinDefaults.enabled] {
            defaults.set(true, forKey: key)
        }
        XCTAssertTrue(ShelfFolders(enabled: true).save(replacing: ShelfFolders(), in: defaults))
        DockShelfTint(mode: .custom).save(defaults: defaults)
        let settings = DockEchoSettings.isolated(defaults)
        settings.controller.panels.pinSets.setEnabled(true)
        settings.controller.panels.pinSets.create()
        settings.controller.panels.launchGroups.create()
        settings.system.shortcuts.start()
        defer { settings.system.shortcuts.stop() }
        let existing = Set(NSApp.windows)
        let owner = DockEchoSettingsWindow(settings: settings)
        let display = DisplayChoice(id: UUID().uuidString, name: "Studio", frame: .zero)
        owner.connectedDisplays = { [display] }
        defer { withExtendedLifetime(owner) {} }
        let window = try XCTUnwrap(NSApp.windows.first { !existing.contains($0) && $0.title == SettingsWindowText.title })
        defer { window.close() }
        let ui = LaunchGroupUI(window: window)
        let content = try XCTUnwrap(window.contentView)
        let table = try XCTUnwrap(ui.controls(NSTableView.self).first)
        window.setContentSize(SettingsWindowLayout.minimumSize)
        func chooseSecondSegment(_ key: String) throws {
            let item = try XCTUnwrap(SettingsSearchIndex.item(key))
            let control = try XCTUnwrap(SettingsSearchLocation(item, in: content)?.control as? NSSegmentedControl)
            control.selectedSegment = 1
            XCTAssertTrue(control.sendAction(control.action, to: control.target))
            ui.settle()
        }
        var verified = 0
        for (index, page) in SettingsCategory.allCases.enumerated() {
            table.selectRowIndexes([index], byExtendingSelection: false)
            ui.settle()
            let items = SettingsSearchIndex.items.filter { $0.category == page }
            let local = items.filter { $0.section == ShelfEditor.display }
            for item in items.filter({ $0.section != ShelfEditor.display }) + local {
                // 两种范围共用同一套表单，不给不可见的控件挂搜索锚点。
                if item.id == local.first?.id {
                    try chooseSecondSegment(ShelfEditor.scopeKey)
                    try chooseSecondSegment(ShelfEditor.modeKey)
                }
                if item.key == NotificationBadgeMode.systemDotKey {
                    try ui.choose(NotificationBadgeMode.dot.label)
                }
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
        XCTAssertEqual(verified, SettingsSearchIndex.items.filter { $0.category != nil }.count)
        XCTAssertGreaterThan(verified, 90)
        print("Settings search: \(verified) destinations across ten pages")
    }
}
