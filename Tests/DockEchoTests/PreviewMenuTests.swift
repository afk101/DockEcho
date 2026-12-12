import AppKit
import XCTest
@testable import DockEcho

final class PreviewMenuTests: XCTestCase {
    @MainActor func testHitTestingAndModifiersOnGridAndScrolledList() throws {
        _ = NSApplication.shared
        let panel = PreviewPanel()
        let target = WindowInfo(element: AXUIElementCreateApplication(-1), windowID: 0, pid: -1,
                                title: "已失效", isMinimized: false)
        for mode in [PreviewMode.thumbnails, .list] {
            let group = PreviewGroup(label: "所属屏幕未知", windows: Array(repeating: target, count: 4))
            let view = panel.content
            let size = view.show(appName: "测试", groups: [group], placeholder: NSImage(),
                                 available: NSSize(width: 310, height: 240), mode: mode, size: .medium)
            panel.setFrame(NSRect(origin: .zero, size: size), display: false)
            view.layoutSubtreeIfNeeded()
            let scroll = try XCTUnwrap(view.subviews.compactMap { $0 as? NSScrollView }.first)
            let tile = try XCTUnwrap(scroll.documentView?.subviews.compactMap { $0 as? PreviewTileView }.last)
            XCTAssertTrue(tile.scrollToVisible(tile.bounds))
            let point = tile.convert(NSPoint(x: tile.bounds.midX, y: tile.bounds.midY), to: nil)
            XCTAssertTrue(view.hitTest(point) === tile)
            var results = [Bool]()
            view.onSelect = { _, option in results.append(option) }
            for flags: NSEvent.ModifierFlags in [[], .option] {
                let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseUp, location: point, modifierFlags: flags,
                                                             timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                                                             eventNumber: 0, clickCount: 1, pressure: 0))
                tile.mouseUp(with: event)
            }
            XCTAssertEqual(results, [false, true])

            let menu = tile.windowMenu()
            let commands = menu.items.filter { !$0.isSeparatorItem }
            XCTAssertEqual(commands.count, 6 + NSScreen.screens.count)
            XCTAssertTrue(commands.allSatisfy { !$0.isEnabled })
            view.menuWillOpen(menu)
            XCTAssertTrue(view.isTrackingMenu)
            view.clear()
            XCTAssertFalse(view.isTrackingMenu)
        }
    }
}
