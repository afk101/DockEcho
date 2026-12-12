import AppKit
import XCTest
@testable import DockEcho

final class AppShortcutMenuTests: XCTestCase {
    private func menu(_ id: String, enabled: Bool, kind: DockItem.Kind = .app) throws -> NSMenu {
        _ = NSApplication.shared
        let defaults = UserDefaults.standard
        let previous = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(previous, forName: UserDefaults.argumentDomain) }
        defaults.setVolatileDomain(previous.merging(["appShortcutsEnabled": enabled]) { _, value in value },
                                   forName: UserDefaults.argumentDomain)
        let view = IconsView(frame: NSRect(x: 0, y: 0, width: 180, height: 90))
        let item = DockItem(id: id, url: URL(fileURLWithPath: "/fixture.app"),
                            name: "Example", isRunning: false, kind: kind)
        view.configure(items: [item], settings: DockSettings())
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: NSPoint(x: 90, y: 35),
            modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        return try XCTUnwrap(view.menu(for: event))
    }

    func testNewWindowIsOptInAndLimitedToSupportedApplications() throws {
        for id in ["com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "com.google.Chrome",
                   "com.microsoft.edgemac", "com.apple.Terminal", "com.googlecode.iterm2"] {
            XCTAssertNil(try menu(id, enabled: false).item(withTitle: "新建窗口"), id)
            XCTAssertNotNil(try menu(id, enabled: true).item(withTitle: "新建窗口")?.action, id)
        }
        XCTAssertNil(try menu("org.example.Editor", enabled: true).item(withTitle: "新建窗口"))
        XCTAssertNil(try menu("com.microsoft.VSCode", enabled: true, kind: .folder).item(withTitle: "新建窗口"))
    }

    func testPrivateWindowMatchesBrowserAndOthersDoNotOfferIt() throws {
        for (id, title) in [("com.google.Chrome", "新建无痕窗口"), ("com.microsoft.edgemac", "新建 InPrivate 窗口")] {
            let enabled = try menu(id, enabled: true)
            XCTAssertNotNil(enabled.item(withTitle: title)?.action)
            XCTAssertNil(enabled.item(withTitle: "使用个人资料"))
            XCTAssertNil(try menu(id, enabled: false).item(withTitle: title))
            XCTAssertNil(try menu("com.microsoft.VSCode", enabled: true).item(withTitle: title))
        }
    }
}
