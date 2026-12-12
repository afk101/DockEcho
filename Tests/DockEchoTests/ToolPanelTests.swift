import AppKit
import XCTest
@testable import DockEcho

final class ToolPanelTests: XCTestCase {
    @MainActor func testToolsAreOptInAndOpenFromFinderOnly() throws {
        _ = NSApplication.shared
        let defaults = UserDefaults.standard
        let old = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(old, forName: UserDefaults.argumentDomain) }
        let view = IconsView(frame: NSRect(x: 0, y: 0, width: 180, height: 90))
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: NSPoint(x: 90, y: 35),
            modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        func toolsItem(_ id: String) -> NSMenuItem? {
            let item = DockItem(id: id, url: URL(fileURLWithPath: "/"), name: "Test", isRunning: true, kind: .app)
            view.configure(items: [item], settings: DockSettings())
            return view.menu(for: event)?.item(withTitle: "小工具…")
        }
        let finder = "com.apple.finder"
        XCTAssertNil(toolsItem(finder))
        defaults.setVolatileDomain(old.merging(["toolsEnabled": true]) { _, v in v }, forName: UserDefaults.argumentDomain)
        XCTAssertNil(toolsItem("com.apple.Safari"))
        let entry = try XCTUnwrap(toolsItem(finder))
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(entry.action), to: entry.target, from: entry))
        let panel = try XCTUnwrap(NSApp.windows.first { $0.title == "小工具" && $0.isVisible })
        defer { panel.close() }
        XCTAssertTrue(try XCTUnwrap(panel.screen).visibleFrame.contains(panel.frame))
    }
}
