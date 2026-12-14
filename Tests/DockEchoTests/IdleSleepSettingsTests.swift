import SwiftUI
import XCTest
@testable import DockEcho

@MainActor
final class IdleSleepSettingsTests: XCTestCase {
    private func render(_ defaults: UserDefaults, compact: Bool) -> LaunchGroupUI {
        let host = NSHostingView(rootView: IdleSleepSettingsGroup()
            .defaultAppStorage(defaults)
            .frame(width: compact ? 320 : 560)
            .padding(SettingsWindowLayout.rowInset)
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, compact ? .dark : .light))
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.appearance = NSAppearance(named: compact ? .darkAqua : .aqua)
        panel.contentView = host
        let ui = LaunchGroupUI(window: panel)
        ui.settle()
        return ui
    }

    func testRealControlsDriveTheMenuAndPersistOnlyPreferences() throws {
        _ = NSApplication.shared
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let defaults = f.defaults
        var releases = [UInt32]()
        let session = IdleSleepSession(create: { _ in 17 }, release: { releases.append($0); return true })
        let app = AppDelegate(settings: .isolated(defaults), notifications: f.center, idleSleep: session)
        let menu = app.startCommands()
        defer { app.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
        let ui = render(defaults, compact: false)
        defer { ui.window.close() }
        let toggle = try XCTUnwrap(ui.controls(NSSwitch.self).first)
        let duration = try XCTUnwrap(ui.controls(NSPopUpButton.self).first)
        XCTAssertEqual(toggle.state, .off)
        XCTAssertFalse(duration.isEnabled)
        XCTAssertEqual(duration.titleOfSelectedItem, "30 分钟")
        toggle.performClick(nil)
        ui.settle()
        XCTAssertTrue(duration.isEnabled)
        XCTAssertEqual(session.state, .idle)
        for value in [15, 30, 60, 120] {
            try ui.choose("\(value) 分钟")
            XCTAssertEqual(defaults.idleSleepMinutes, value)
            XCTAssertNotNil(menu.item(withTitle: "临时保持唤醒 \(value) 分钟"))
        }
        let start = try XCTUnwrap(menu.item(withTitle: "临时保持唤醒 120 分钟"))
        menu.performActionForItem(at: menu.index(of: start))
        guard case .active = session.state else { return XCTFail("Menu did not start") }
        toggle.performClick(nil)
        ui.settle()
        XCTAssertEqual(releases, [17])
        XCTAssertNil(menu.items.first { $0.title.contains("唤醒") })
        XCTAssertFalse(duration.isEnabled)
        XCTAssertEqual(duration.titleOfSelectedItem, "120 分钟")
        toggle.performClick(nil)
        ui.settle()
        XCTAssertEqual(session.state, .idle)
        let reader = try XCTUnwrap(UserDefaults(suiteName: f.suite))
        let reopened = render(reader, compact: true)
        defer { reopened.window.close() }
        XCTAssertEqual(reopened.controls(NSSwitch.self).first?.state, .on)
        XCTAssertEqual(reopened.controls(NSPopUpButton.self).first?.titleOfSelectedItem, "120 分钟")
        XCTAssertEqual(Set(reader.persistentDomain(forName: f.suite)?.keys.map { $0 } ?? []),
                       Set([IdleSleepDefaults.enabled, IdleSleepDefaults.duration]))
        for view in [ui, reopened] {
            let content = try XCTUnwrap(view.window.contentView)
            for control in view.controls(NSControl.self) {
                XCTAssertTrue(content.bounds.contains(control.convert(control.bounds, to: content)))
            }
        }
    }
}
