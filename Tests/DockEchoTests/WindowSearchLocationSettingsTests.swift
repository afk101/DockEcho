import SwiftUI
import XCTest
@testable import DockEcho

@MainActor
final class WindowSearchLocationSettingsTests: XCTestCase {
    private func render(_ defaults: UserDefaults, compact: Bool) -> LaunchGroupUI {
        let content = NSHostingView(rootView: DockEchoSettings.isolated(defaults).system
            .defaultAppStorage(defaults)
            .frame(width: compact ? 320 : 520)
            .padding(SettingsWindowLayout.rowInset)
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, compact ? .dark : .light))
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: content.fittingSize),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.appearance = NSAppearance(named: compact ? .darkAqua : .aqua)
        panel.contentView = content
        let ui = LaunchGroupUI(window: panel)
        ui.settle()
        return ui
    }

    private func picker(_ ui: LaunchGroupUI) throws -> NSPopUpButton {
        let controls = ui.controls(NSPopUpButton.self)
        controls.forEach { $0.menu?.update() }
        return try XCTUnwrap(controls.first { $0.itemTitles.contains("仅同名") })
    }

    func testNativePickerDefaultsOffPersistsAndLeavesMoveAndSleepUntouched() throws {
        _ = NSApplication.shared
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let defaults = f.defaults
        defaults.set(true, forKey: WindowSearchDefaults.moveHere)
        defaults.set(60, forKey: IdleSleepDefaults.duration)
        XCTAssertEqual(defaults.windowSearchLocation, .off)
        let ui = render(defaults, compact: false)
        defer { ui.window.close() }
        let control = try picker(ui)
        XCTAssertFalse(control.isEnabled)
        XCTAssertEqual(control.titleOfSelectedItem, "关闭")
        XCTAssertEqual(control.itemTitles, ["关闭", "仅同名", "全部"])
        XCTAssertNil(defaults.object(forKey: WindowSearchDefaults.location))
        defaults.set(true, forKey: WindowSearchDefaults.enabled)
        ui.settle()
        XCTAssertTrue(control.isEnabled)
        for mode in [WindowSearchLocationMode.duplicates, .all, .off, .duplicates] {
            try ui.choose(mode.title)
            XCTAssertEqual(control.titleOfSelectedItem, mode.title)
            XCTAssertEqual(defaults.windowSearchLocation, mode)
        }
        defaults.set(false, forKey: WindowSearchDefaults.enabled)
        ui.settle()
        XCTAssertFalse(control.isEnabled)
        let reader = try XCTUnwrap(UserDefaults(suiteName: f.suite))
        let compact = render(reader, compact: true)
        defer { compact.window.close() }
        XCTAssertEqual(try picker(compact).titleOfSelectedItem, "仅同名")
        XCTAssertEqual(reader.windowSearchLocation, .duplicates)
        XCTAssertTrue(reader.windowSearchMoveHere)
        XCTAssertFalse(reader.windowSearchFrontOnly)
        XCTAssertEqual(reader.idleSleepMinutes, 60)
        for page in [ui, compact] {
            let content = try XCTUnwrap(page.window.contentView)
            let item = try picker(page)
            XCTAssertTrue(content.bounds.contains(item.convert(item.bounds, to: content)))
        }
    }

    func testUnrecognizedPreferenceFallsBackToOffWithoutRewritingIt() throws {
        _ = NSApplication.shared
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        f.defaults.set("unknown", forKey: WindowSearchDefaults.location)
        let ui = render(f.defaults, compact: true)
        defer { ui.window.close() }
        XCTAssertEqual(f.defaults.windowSearchLocation, .off)
        XCTAssertEqual(try picker(ui).titleOfSelectedItem, "关闭")
        XCTAssertEqual(f.defaults.string(forKey: WindowSearchDefaults.location), "unknown")
    }
}
