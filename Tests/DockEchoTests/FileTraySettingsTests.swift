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
        XCTAssertEqual(controls.map(\.state), [.off, .off, .off])
        let open = try XCTUnwrap(controls.first)
        let reveal = try XCTUnwrap(controls.dropFirst().first)
        let enabled = try XCTUnwrap(controls.last)
        enabled.state = .on
        XCTAssertTrue(enabled.sendAction(enabled.action, to: enabled.target))
        XCTAssertTrue(defaults.fileTrayEnabled)
        XCTAssertFalse(defaults.openFilesOnDrop)
        XCTAssertFalse(defaults.dragWindowsEnabled)
        reveal.state = .on
        XCTAssertTrue(reveal.sendAction(reveal.action, to: reveal.target))
        XCTAssertTrue(defaults.dragWindowsEnabled)
        XCTAssertFalse(defaults.openFilesOnDrop)
        XCTAssertTrue(defaults.fileTrayEnabled)
        open.state = .on
        XCTAssertTrue(open.sendAction(open.action, to: open.target))
        XCTAssertTrue(defaults.fileTrayEnabled)
        XCTAssertTrue(defaults.openFilesOnDrop)
        let reopened = makePanel(.darkAqua)
        let nextView = try XCTUnwrap(reopened.contentView)
        let next = switches(nextView)
        XCTAssertEqual(next.map(\.state), controls.map(\.state))
        try FileTrayPanelTests.capture(nextView, name: "settings-dark")
        XCTAssertFalse(panel.isVisible || reopened.isVisible)
    }
}
