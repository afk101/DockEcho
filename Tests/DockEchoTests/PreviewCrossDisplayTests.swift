import AppKit
import XCTest
@testable import DockEcho

@MainActor
final class PreviewCrossDisplayTests: XCTestCase {
    func testLargestOverlapAloneNeverOffersAMove() {
        let left = CGRect(x: -1200, y: 0, width: 1200, height: 900)
        let right = CGRect(x: 0, y: 0, width: 1400, height: 900)
        let displays = [MoveDisplay(id: 1, key: "left", frame: left, visible: left),
                        MoveDisplay(id: 2, key: "right", frame: right, visible: right)]
        func route(_ frame: CGRect, _ local: CGDirectDisplayID = 2) -> SearchWindowMove? {
            SearchWindowMove.previewRoute(for: frame, to: local, displays: displays)
        }
        XCTAssertEqual(route(left)?.source.id, 1)
        XCTAssertEqual(route(right, 1)?.destination.id, 1)
        XCTAssertNil(route(right))
        XCTAssertNil(route(left.offsetBy(dx: 10, dy: 0))) // straddling
        XCTAssertNil(route(left.offsetBy(dx: -10, dy: 0))) // partly offscreen
        XCTAssertNil(route(left.offsetBy(dx: -1300, dy: 0))) // offscreen
        XCTAssertNil(route(.zero))
        XCTAssertNil(route(left, 0))
        XCTAssertNil(route(left, 3))
        XCTAssertNil(SearchWindowMove.previewRoute(for: left, to: 2, displays: displays + [displays[0]]))
        let inset = MoveDisplay(id: 1, key: "left", frame: left, visible: left.insetBy(dx: 0, dy: 24))
        XCTAssertNil(SearchWindowMove.previewRoute(for: left, to: 2, displays: [inset, displays[1]]))
        XCTAssertNotNil(SearchWindowMove.previewRoute(for: inset.visible, to: 2, displays: [inset, displays[1]]))
    }

    func testButtonOwnsItsPressAndOnlySelectsTheAlternateOnTheTargetWindow() throws {
        _ = NSApplication.shared
        let panel = PreviewPanel()
        let view = panel.content
        let rows = (1...2).map {
            WindowInfo(element: AXUIElementCreateApplication(pid_t(-$0)), windowID: CGWindowID($0),
                       pid: -1, title: "同名文稿", isMinimized: false)
        }
        for mode in [PreviewMode.thumbnails, .list] {
            for original in [false, true] {
                let primary = original ? "在原屏切换" : "移到本屏"
                let alternate = original ? "移到本屏" : "在原屏切换"
                let groups = [PreviewGroup(label: "本屏", windows: [rows[0]]),
                              PreviewGroup(label: "其他屏 2", windows: [rows[1]])]
                let size = view.show(appName: "测试", groups: groups,
                    placeholder: NSImage(), available: NSSize(width: PreviewPanelConstants.minimumWidth, height: 144),
                    mode: mode, size: .small, minimizeVisibility: .always,
                    crossDisplayOriginalFirst: { $0.windowID == 2 ? original : nil })
                panel.setFrame(NSRect(origin: .zero, size: size), display: false)
                view.layoutSubtreeIfNeeded()
                let scroll = try XCTUnwrap(view.subviews.compactMap { $0 as? NSScrollView }.first)
                let tiles = try XCTUnwrap(scroll.documentView?.subviews.compactMap { $0 as? PreviewTileView })
                let tile = try XCTUnwrap(tiles.last)
                XCTAssertFalse(try XCTUnwrap(tiles.first).hasCrossDisplayActions)
                XCTAssertTrue(tile.scrollToVisible(tile.bounds))
                let button = try XCTUnwrap(tile.subviews.compactMap { $0 as? NSButton }.first { $0.title == alternate })
                XCTAssertTrue(button.acceptsFirstMouse(for: nil))
                XCTAssertTrue(tile.bounds.contains(button.frame))
                XCTAssertTrue(tile.visibleRect.contains(button.frame))
                let hint = try XCTUnwrap(tile.subviews.compactMap { $0 as? NSTextField }.first {
                    $0.stringValue == "单击" + primary
                })
                XCTAssertFalse(try XCTUnwrap(hint.cell).truncatesLastVisibleLine)
                XCTAssertGreaterThanOrEqual(hint.frame.width, hint.intrinsicContentSize.width)
                for other in tile.subviews where other !== button {
                    XCTAssertFalse(other.frame.intersects(button.frame), "\(mode): \(other)")
                }
                XCTAssertTrue(tile.accessibilityLabel()?.contains(primary) == true)
                XCTAssertTrue(button.accessibilityLabel()?.contains(alternate) == true)
                XCTAssertTrue(button.accessibilityLabel()?.contains("其他屏 2") == true)
                let slot = tile.convert(NSPoint(x: button.frame.midX, y: button.frame.midY), to: nil)
                let body = tile.convert(NSPoint(x: tile.bounds.midX, y: tile.bounds.midY), to: nil)
                XCTAssertTrue(view.hitTest(slot) === button)
                XCTAssertTrue(view.hitTest(body) === tile)
                var results = [Bool]()
                view.onSelect = { info, option in
                    XCTAssertEqual(info.windowID, 2)
                    results.append(option)
                }
                func mouse(_ type: NSEvent.EventType, _ point: NSPoint, option: Bool = false) throws -> NSEvent {
                    try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: option ? .option : [],
                        timestamp: 0, windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
                }
                // Releasing a press on the other target must not dispatch either command.
                tile.mouseDown(with: try mouse(.leftMouseDown, body))
                tile.mouseUp(with: try mouse(.leftMouseUp, slot))
                tile.mouseDown(with: try mouse(.leftMouseDown, slot))
                tile.mouseUp(with: try mouse(.leftMouseUp, body))
                XCTAssertTrue(results.isEmpty)
                button.performClick(nil)
                XCTAssertEqual(results, [true])
                for option in [false, true] {
                    tile.mouseDown(with: try mouse(.leftMouseDown, body))
                    tile.mouseUp(with: try mouse(.leftMouseUp, body, option: option))
                }
                XCTAssertEqual(results, [true, false, true])
                let height = tile.frame.height
                _ = view.remove(rows[0])
                XCTAssertEqual(tile.frame.height, height)
                XCTAssertEqual(tile.frame.minY, 0)
                view.clear()
                XCTAssertFalse(button.isEnabled)
                XCTAssertNil(tile.accessibilityLabel())
                XCTAssertNotEqual(button.accessibilityLabel()?.contains("同名文稿"), true)
                button.performClick(nil)
                XCTAssertEqual(results.count, 3)
            }
        }
    }

    func testAutoLayoutBudgetsASecondLineOnlyOnRowsWithAnAction() {
        let space = NSSize(width: 480, height: 356)
        let regular = WindowPreviewLayout(counts: [1, 1], available: space, mode: .automatic, size: .small)
        let withAction = WindowPreviewLayout(counts: [1, 1], available: space, mode: .automatic, size: .small,
                                             actions: IndexSet(integer: 1))
        XCTAssertFalse(regular.isList)
        XCTAssertTrue(withAction.isList)
        XCTAssertEqual(withAction.tiles.map(\.height), [PreviewPanelConstants.listHeight,
            PreviewPanelConstants.listHeight + PreviewPanelConstants.actionRow])
    }

    func testClickChoiceNeverOffersHoverActions() throws {
        _ = NSApplication.shared
        let panel = PreviewPanel()
        let info = WindowInfo(element: AXUIElementCreateApplication(-1), windowID: 2, pid: -1,
                              title: "同名文稿", isMinimized: false)
        _ = panel.content.show(appName: "测试", groups: [PreviewGroup(label: "其他屏", windows: [info])],
            placeholder: NSImage(), available: NSSize(width: 420, height: 320), mode: .list, size: .medium,
            choosing: true, crossDisplayOriginalFirst: { _ in XCTFail("must not query move capability"); return true })
        let scroll = try XCTUnwrap(panel.content.subviews.compactMap { $0 as? NSScrollView }.first)
        let tile = try XCTUnwrap(scroll.documentView?.subviews.compactMap { $0 as? PreviewTileView }.first)
        XCTAssertFalse(tile.hasCrossDisplayActions)
        XCTAssertTrue(tile.subviews.compactMap { $0 as? NSButton }.isEmpty)
        XCTAssertTrue(tile.accessibilityLabel()?.contains("#2") == true)
    }
}
