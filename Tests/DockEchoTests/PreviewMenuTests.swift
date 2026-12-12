import AppKit
import XCTest
@testable import DockEcho

final class PreviewMenuTests: XCTestCase {
    @MainActor func testPinCommandsRequireMatchingPreviewOwnerAndExplicitOptIn() throws {
        let host = try PinHost()
        defer { host.stop() }
        let view = PreviewPanel().content
        let info = WindowInfo(element: AXUIElementCreateApplication(-1), windowID: 0, pid: host.windows.app.pid,
                              title: "不可公开的标题", isMinimized: false)
        let pins = PreviewPinMenu(owner: host.windows.app, screen: host.screen, controller: host.controller) { _ in
            XCTFail("An unavailable window must not start editing")
            return false
        }
        let group = PreviewGroup(label: "本屏", windows: [info])
        for mode in [PreviewMode.thumbnails, .list] {
            _ = view.show(appName: "样本", groups: [group], placeholder: NSImage(),
                          available: NSSize(width: 420, height: 320), mode: mode, size: .medium, pinMenu: pins)
            let scroll = try XCTUnwrap(view.subviews.compactMap { $0 as? NSScrollView }.first)
            let tile = try XCTUnwrap(scroll.documentView?.subviews.compactMap { $0 as? PreviewTileView }.first)
            let menu = tile.windowMenu()
            XCTAssertFalse(try XCTUnwrap(menu.item(withTitle: WindowPinDefaults.menuTitle)).isEnabled)
            XCTAssertFalse(menu.items.contains { $0.title.contains(info.title) })
            host.defaults.set(false, forKey: WindowPinDefaults.enabled)
            XCTAssertNil(tile.windowMenu().item(withTitle: WindowPinDefaults.menuTitle))
            host.defaults.set(true, forKey: WindowPinDefaults.enabled)
            let other = WindowSearchApp(pid: 812, bundleID: host.windows.app.bundleID, name: host.windows.app.name)
            tile.pinMenu = PreviewPinMenu(owner: other, screen: host.screen, controller: host.controller) { _ in false }
            XCTAssertNil(tile.windowMenu().item(withTitle: WindowPinDefaults.menuTitle))
        }
    }

    @MainActor func testPresentationClearsTrackingMenuAndRetainedThumbnail() throws {
        let host = try PinHost()
        defer { host.stop() }
        let work = PreviewWork(privacy: host.privacy)
        let preview = PreviewPanel().content
        let info = WindowInfo(element: AXUIElementCreateApplication(-1), windowID: 731, pid: -1,
                              title: "私人窗口-731", isMinimized: false)
        _ = preview.show(appName: "样本", groups: [PreviewGroup(label: "样本屏幕", windows: [info])],
                         placeholder: NSImage(size: NSSize(width: 16, height: 16)),
                         available: NSSize(width: 420, height: 360), mode: .thumbnails, size: .medium)
        let scroll = try XCTUnwrap(preview.subviews.compactMap { $0 as? NSScrollView }.first)
        let tile = try XCTUnwrap(scroll.documentView?.subviews.compactMap { $0 as? PreviewTileView }.first)
        let thumb = try XCTUnwrap(tile.subviews.compactMap { $0 as? NSImageView }.first)
        XCTAssertNotNil(thumb.image)
        let commands = tile.windowMenu()
        preview.menuWillOpen(commands)
        preview.afterMenu = { XCTFail("must not resume the previous hover") }
        work.clearPanel = preview.clear
        host.privacy.presentationProtected = true
        XCTAssertNil(tile.toolTip)
        XCTAssertNil(thumb.image)
        XCTAssertTrue(preview.isEmpty && commands.items.isEmpty)
        XCTAssertFalse(preview.isTrackingMenu)
        host.privacy.presentationProtected = false
        preview.menuDidClose(commands)
        XCTAssertTrue(tile.windowMenu().items.isEmpty)
        XCTAssertTrue(preview.isEmpty && commands.items.isEmpty)
    }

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
