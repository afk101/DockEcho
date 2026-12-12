import AppKit
import XCTest
@testable import DockEcho

final class ToolPanelTests: XCTestCase {
    @MainActor func testToolsAreOptInAndOpenFromFinderOnly() throws {
        _ = NSApplication.shared
        let suite = "tool-panel." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let view = IconsView(frame: NSRect(x: 0, y: 0, width: 180, height: 90))
        let screen = NSRect(x: 40, y: 50, width: 320, height: 130)
        var presented: [NSPanel] = []
        view.defaults = defaults
        view.panels.tools = ToolPanel(defaults: defaults, viewport: { _ in screen }) { presented.append($0) }
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: NSPoint(x: 90, y: 35),
            modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        func toolsItem(_ id: String) -> NSMenuItem? {
            let item = DockItem(id: id, url: URL(fileURLWithPath: "/"), name: "Test", isRunning: true, kind: .app)
            view.configure(items: [item], settings: DockSettings())
            return view.menu(for: event)?.item(withTitle: "小工具…")
        }
        let finder = "com.apple.finder"
        XCTAssertNil(toolsItem(finder))
        let originalLength = view.metrics.windowLength(view.items)
        view.toolPanel.show()
        XCTAssertTrue(presented.isEmpty)
        defaults.set(true, forKey: "toolsEnabled")
        XCTAssertNil(toolsItem("example.other"))
        let entry = try XCTUnwrap(toolsItem(finder))
        XCTAssertEqual(view.metrics.windowLength(view.items), originalLength)
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(entry.action), to: entry.target, from: entry))
        let panel = try XCTUnwrap(presented.first)
        defer { view.toolPanel.close() }
        XCTAssertFalse(panel.isVisible)
        panel.contentView?.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertNotNil(panel.contentView)
        XCTAssertTrue(screen.contains(panel.frame), "\(panel.frame)")
        defaults.set(false, forKey: "toolsEnabled")
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertNil(panel.contentView, "关闭后必须卸载时钟")
        XCTAssertNil(toolsItem(finder))
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(entry.action), to: entry.target, from: entry))
        XCTAssertEqual(presented.count, 1)
    }

    func testClockFollowsLocaleTimeZoneAndSeconds() throws {
        let date = Date(timeIntervalSince1970: 23 * 3600 + 34 * 60 + 56)
        let gmt = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let east = try XCTUnwrap(TimeZone(secondsFromGMT: 8 * 3600))
        let uk = Locale(identifier: "en_GB")
        let london = LocalClock.labels(at: date, seconds: false, locale: uk, timeZone: gmt)
        let shanghai = LocalClock.labels(at: date, seconds: true, locale: uk, timeZone: east)
        XCTAssertEqual(london.time, "23:34")
        XCTAssertTrue(["7:34:56", "07:34:56"].contains(shanghai.time))
        XCTAssertNotEqual(london.day, shanghai.day)
        let us = LocalClock.labels(at: date, seconds: false, locale: Locale(identifier: "en_US"), timeZone: gmt)
        XCTAssertTrue(us.time.contains("11:34"))
        XCTAssertTrue(us.time.contains("PM"))
    }
}
