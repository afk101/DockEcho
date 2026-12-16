import SwiftUI
import XCTest
@testable import DockEcho

final class FileTraySettingsTests: XCTestCase {
    @MainActor func testSettingsSwitchesPersistIndependently() throws {
        _ = NSApplication.shared
        let suite = "DockEcho.TraySettings." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        func makePanel(_ appearance: NSAppearance.Name) -> NSPanel {
            let view = NSHostingView(rootView: FileTraySettings().defaultAppStorage(defaults)
                .padding(FileTrayConstants.inset).frame(width: SettingsWindowLayout.minimumGroupWidth)
                .background(Color(nsColor: .windowBackgroundColor)))
            let panel = NSPanel(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                                styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
            panel.appearance = NSAppearance(named: appearance)
            panel.contentView = view
            view.layoutSubtreeIfNeeded()
            return panel
        }
        func switches(_ root: NSView) -> [NSSwitch] {
            root.subviews.compactMap { $0 as? NSSwitch } + root.subviews.flatMap(switches)
        }
        let panel = makePanel(.aqua)
        let view = try XCTUnwrap(panel.contentView)
        XCTAssertEqual(view.bounds.width, SettingsWindowLayout.minimumGroupWidth)
        try FileTrayPanelTests.capture(view, name: "settings-light")
        let controls = switches(view).sorted {
            $0.convert($0.bounds, to: nil).midY > $1.convert($1.bounds, to: nil).midY
        }
        XCTAssertEqual(controls.map(\.state), [.on, .off, .off, .off, .on, .off, .off])
        XCTAssertEqual(controls.last?.isEnabled, false)
        let shift = try XCTUnwrap(controls.first { $0.accessibilityLabel() == FileTrayConstants.shiftTitle })
        XCTAssertFalse(shift.isEnabled)
        XCTAssertNil(defaults.object(forKey: FileTrayConstants.shiftKey))
        let open = try XCTUnwrap(controls.first)
        let reveal = try XCTUnwrap(controls.dropFirst().first)
        let enabled = try XCTUnwrap(controls.dropFirst(2).first)
        enabled.state = .on
        XCTAssertTrue(enabled.sendAction(enabled.action, to: enabled.target))
        XCTAssertTrue(defaults.fileTrayEnabled)
        XCTAssertTrue(defaults.openFilesOnDrop)
        XCTAssertFalse(defaults.dragWindowsEnabled)
        reveal.state = .on
        XCTAssertTrue(reveal.sendAction(reveal.action, to: reveal.target))
        XCTAssertTrue(defaults.dragWindowsEnabled)
        XCTAssertTrue(defaults.openFilesOnDrop)
        XCTAssertTrue(defaults.fileTrayEnabled)
        open.state = .off
        XCTAssertTrue(open.sendAction(open.action, to: open.target))
        XCTAssertTrue(defaults.fileTrayEnabled)
        XCTAssertFalse(defaults.openFilesOnDrop)
        let reopened = makePanel(.darkAqua)
        let nextView = try XCTUnwrap(reopened.contentView)
        let next = switches(nextView).sorted {
            $0.convert($0.bounds, to: nil).midY > $1.convert($1.bounds, to: nil).midY
        }
        XCTAssertEqual(next.map(\.state), controls.map(\.state))
        try FileTrayPanelTests.capture(nextView, name: "settings-dark")
        XCTAssertFalse(panel.isVisible || reopened.isVisible)
    }

    @MainActor func testTrayPreviewSwitchesOnFilesPageAndRelaunch() throws {
        _ = NSApplication.shared
        let env = ProcessInfo.processInfo.environment
        let phase = env["DOCKECHO_TRAY_PREVIEW_PHASE"]
        let id = env["DOCKECHO_TRAY_PREVIEW_SUITE"].flatMap(UUID.init(uuidString:)) ?? UUID()
        let suite = "DockEcho.TrayPreview." + id.uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { if phase != "write" { defaults.removePersistentDomain(forName: suite) } }
        if phase != "read" {
            defaults.set(true, forKey: FileTrayConstants.enabledKey)
            defaults.set(true, forKey: FolderPreviewDefaults.previewFiles)
            XCTAssertFalse(defaults.canPreviewFromTray)
            XCTAssertTrue(defaults.trayPreviewSelectionOnly)
        }
        let existing = NSApp.windows
        let owner = DockEchoSettingsWindow(settings: .isolated(defaults))
        defer { withExtendedLifetime(owner) {} }
        let window = try XCTUnwrap(NSApp.windows.first { !existing.contains($0) && $0.title == SettingsWindowText.title })
        defer { window.close() }
        let ui = LaunchGroupUI(window: window)
        ui.settle()
        let sidebar = try XCTUnwrap(ui.controls(NSTableView.self).first)
        sidebar.selectRowIndexes([try XCTUnwrap(SettingsCategory.allCases.firstIndex(of: .files))],
                                 byExtendingSelection: false)
        ui.settle()
        let toggles = ui.controls(NSSwitch.self).sorted {
            $0.convert($0.bounds, to: nil).midY > $1.convert($1.bounds, to: nil).midY
        }
        let preview = try XCTUnwrap(toggles.dropFirst(3).first)
        let selection = try XCTUnwrap(toggles.dropFirst(4).first)
        if phase != "read" {
            XCTAssertFalse(selection.isEnabled)
            preview.performClick(nil)
            ui.settle()
            XCTAssertTrue(defaults.canPreviewFromTray)
            XCTAssertTrue(selection.isEnabled)
            selection.performClick(nil)
            ui.settle()
            XCTAssertTrue(defaults.synchronize())
        }
        XCTAssertEqual(preview.state, .on)
        XCTAssertEqual(selection.state, .off)
        XCTAssertTrue(defaults.canPreviewFromTray)
        XCTAssertFalse(defaults.trayPreviewSelectionOnly)
        XCTAssertTrue(defaults.bool(forKey: FolderPreviewDefaults.previewFiles))
        XCTAssertFalse(defaults.bool(forKey: FolderPreviewDefaults.enabled))
        for dark in [false, true] {
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.setContentSize(dark ? SettingsWindowLayout.minimumSize : SettingsWindowLayout.size)
            selection.scrollToVisible(selection.bounds.insetBy(dx: 0, dy: -SettingsWindowLayout.margin))
            ui.settle()
            try FileTrayPanelTests.capture(try XCTUnwrap(window.contentView), name: dark ? "b2-settings-dark" : "b2-settings-light")
        }
    }
}
