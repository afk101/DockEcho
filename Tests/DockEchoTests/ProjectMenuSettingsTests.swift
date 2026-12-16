import SwiftUI
import XCTest
@testable import DockEcho

final class ProjectMenuSettingsTests: XCTestCase {
    @MainActor
    func testFiveIndependentSwitchesSaveToTheHostedDomainAndReopen() throws {
        _ = NSApplication.shared
        let suite = "DockEcho.ProjectSettings." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.vsCodeRecentProjectLimit = 25

        func page(_ scheme: ColorScheme, width: CGFloat) throws -> NSPanel {
            let reader = try XCTUnwrap(UserDefaults(suiteName: suite))
            let host = NSHostingView(rootView: ProjectMenuSettingsPage().defaultAppStorage(reader)
                .environment(\.colorScheme, scheme).frame(width: width))
            XCTAssertEqual(host.fittingSize.width, width)
            let panel = NSPanel(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.contentView = host
            host.layoutSubtreeIfNeeded()
            XCTAssertFalse(panel.isVisible)
            return panel
        }
        func switches(_ view: NSView) -> [NSSwitch] {
            if let toggle = view as? NSSwitch { return [toggle] }
            return view.subviews.flatMap(switches).sorted { $0.convert($0.bounds, to: nil).midY > $1.convert($1.bounds, to: nil).midY }
        }

        let light = try page(.light, width: 340)
        let controls = switches(try XCTUnwrap(light.contentView))
        XCTAssertEqual(controls.map(\.state), [.on, .off, .off, .off, .off, .on])
        XCTAssertEqual(controls.last?.isEnabled, false)
        let keys = ["projectMenuRecents.com.microsoft.VSCode", "projectMenuRecents.com.todesktop.230313mzl4w4u92",
                    "projectMenuRecents.com.apple.dt.Xcode", "projectMenuRecents.com.apple.finder", "projectMenuPinning"]
        for (key, control) in zip(keys, controls) {
            XCTAssertNil(defaults.object(forKey: key))
            control.performClick(nil)
            XCTAssertEqual(defaults.object(forKey: key) as? Bool, key != keys.first)
        }
        XCTAssertFalse(light.isVisible)
        let dark = try page(.dark, width: 520)
        XCTAssertEqual(switches(try XCTUnwrap(dark.contentView)).map(\.state), [.off, .on, .on, .on, .on, .on])
        XCTAssertGreaterThan(light.frame.height, dark.frame.height)
        XCTAssertEqual(defaults.vsCodeRecentProjectLimit, 25)
    }
}
