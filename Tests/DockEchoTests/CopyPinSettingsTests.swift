import SwiftUI
import XCTest
@testable import DockEcho

@MainActor
final class CopyPinSettingsTests: XCTestCase {
    func testDisplayPageOptsInToRunningFirstAndRemembersRecentChoice() throws {
        _ = NSApplication.shared
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = DockEchoSettings.isolated(defaults)
        let store = settings.controller.panels.pinSets
        store.setEnabled(true)
        store.create()
        let catalog = defaults.data(forKey: PinSetDefaults.key)
        let before = Set(NSApp.windows)
        let owner = DockEchoSettingsWindow(settings: settings)
        defer { withExtendedLifetime(owner) {} }
        let window = try XCTUnwrap(NSApp.windows.first { !before.contains($0) && $0.title == SettingsWindowText.title })
        defer { window.close() }
        let ui = LaunchGroupUI(window: window)
        ui.settle()
        let sidebar = try XCTUnwrap(ui.controls(NSTableView.self).first)
        sidebar.selectRowIndexes([try XCTUnwrap(SettingsCategory.allCases.firstIndex(of: .displays))],
                                 byExtendingSelection: false)
        ui.settle()
        // SwiftUI owns the accessibility nodes. In the native view tree use the two new
        // switches after the master switch, not a global index on the display page.
        func toggle(_ key: String) throws -> NSSwitch {
            let item = try XCTUnwrap(SettingsSearchIndex.item(key))
            let row = try XCTUnwrap(SettingsSearchLocation(item, in: try XCTUnwrap(window.contentView))?.row)
            return try XCTUnwrap(ui.controls(NSSwitch.self).first { $0.convert($0.bounds, to: row).intersects(row.bounds) })
        }
        let allow = try toggle("copy-pin")
        let recent = try toggle("pin-recent")
        allow.scrollToVisible(allow.bounds)
        ui.settle()
        XCTAssertEqual(allow.state, .off)
        XCTAssertEqual(recent.state, .off)
        XCTAssertFalse(recent.isEnabled)
        XCTAssertTrue(window.makeFirstResponder(allow))
        XCTAssertTrue(window.firstResponder === allow)
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            window.sendEvent(try XCTUnwrap(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [],
                timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: " ",
                charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49)))
        }
        ui.settle()
        XCTAssertEqual(allow.state, .on)
        XCTAssertTrue(defaults.bool(forKey: CopyPinDefaults.enabled))
        XCTAssertTrue(recent.isEnabled)
        XCTAssertEqual(recent.state, .off)
        XCTAssertTrue(window.makeFirstResponder(recent))
        recent.performClick(nil)
        ui.settle()
        allow.performClick(nil)
        ui.settle()
        XCTAssertFalse(recent.isEnabled)
        XCTAssertEqual(recent.state, .on)
        XCTAssertEqual(defaults.data(forKey: PinSetDefaults.key), catalog)
        XCTAssertTrue(defaults.synchronize())
        let reopened = try XCTUnwrap(UserDefaults(suiteName: suite))
        XCTAssertFalse(reopened.bool(forKey: CopyPinDefaults.enabled))
        XCTAssertTrue(reopened.bool(forKey: CopyPinDefaults.includeRecent))
    }

    func testCompactAndWideSettingsAndLongGroupName() throws {
        _ = NSApplication.shared
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PinSetStore(defaults: defaults)
        store.setEnabled(true)
        store.create()
        let id = try XCTUnwrap(store.active?.id)
        for dark in [false, true] {
            store.rename(id, to: dark ? String(repeating: "联合研发·", count: 20) : "开发")
            defaults.set(dark, forKey: CopyPinDefaults.enabled)
            let width: CGFloat = dark ? 320 : 511
            let view = NSHostingView(rootView: PinSetSettings(store: store)
                .frame(width: width).padding(SettingsWindowLayout.rowInset)
                .background(Color(nsColor: .windowBackgroundColor))
                .environment(\.colorScheme, dark ? .dark : .light))
            let window = NSPanel(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                                 styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            defer { window.close() }
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.contentView = view
            let ui = LaunchGroupUI(window: window)
            ui.settle()
            XCTAssertNil(store.issue)
            XCTAssertEqual(view.bounds.width, width + 2 * SettingsWindowLayout.rowInset)
            XCTAssertEqual(ui.controls(NSSwitch.self).map(\.state), [.on, dark ? .on : .off, .off, .off])
            try ui.capture(dark ? "copy-pin-dark" : "copy-pin-light")
        }
    }
}
