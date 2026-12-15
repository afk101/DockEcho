import AppKit
import XCTest
@testable import DockEcho

@MainActor
final class PreviewMinimizeTests: XCTestCase {
    private func makeTile(_ panel: PreviewPanel, mode: PreviewMode, visibility: PreviewMinimizeVisibility?,
                          height: CGFloat = 240, count: Int = 1) throws -> PreviewTileView {
        let rows = (0..<count).map { index in
            WindowInfo(element: AXUIElementCreateApplication(-1), windowID: CGWindowID(index + 1), pid: -1,
                       title: index == 0 ? "" : "中文评审 👩🏽‍💻 · 年度规划与多屏窗口操作方案（待确认）_修订版_\(index).pages",
                       isMinimized: false)
        }
        let content = panel.content
        let size = content.show(appName: "测试", groups: [PreviewGroup(label: "本屏 · ", windows: rows)],
                                placeholder: NSImage(size: NSSize(width: 32, height: 32)),
                                available: NSSize(width: PreviewPanelConstants.minimumWidth, height: height),
                                mode: mode, size: .small, minimizeVisibility: visibility)
        panel.setFrame(NSRect(origin: .zero, size: size), display: false)
        content.layoutSubtreeIfNeeded()
        let scroll = try XCTUnwrap(content.subviews.compactMap { $0 as? NSScrollView }.first)
        let tile = try XCTUnwrap(scroll.documentView?.subviews.compactMap { $0 as? PreviewTileView }.last)
        if count > 1 { XCTAssertTrue(tile.scrollToVisible(tile.bounds)) }
        return tile
    }

    private func button(_ label: String, in tile: PreviewTileView) throws -> NSButton {
        try XCTUnwrap(tile.subviews.compactMap { $0 as? NSButton }.first { $0.toolTip == label })
    }

    private func event(_ type: NSEvent.EventType, at point: NSPoint, in panel: PreviewPanel) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [.option],
                                        timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                                        eventNumber: 0, clickCount: 1, pressure: 1))
    }

    func testHoverSlotNeverMovesOrSelectsTheCardWhenUnavailableOrDraggedAcross() throws {
        _ = NSApplication.shared
        let panel = PreviewPanel()
        panel.content.onSelect = { _, _ in XCTFail("button slot selected the card") }
        panel.content.onCommand = { _, _ in XCTFail("unverified window received a command") }
        for mode in [PreviewMode.list, .thumbnails] {
            let original = try makeTile(panel, mode: mode, visibility: nil)
            XCTAssertEqual(original.subviews.compactMap { $0 as? NSButton }.count, 2)
            XCTAssertTrue(original.toolTip?.hasPrefix("未命名窗口") == true)
            let tile = try makeTile(panel, mode: mode, visibility: .hover, count: 12)
            let minimize = try button("最小化窗口", in: tile)
            let menu = try button("窗口操作", in: tile)
            let close = try button("关闭窗口", in: tile)
            let before = tile.subviews.map(\.frame)
            let slot = tile.convert(NSPoint(x: minimize.frame.midX, y: minimize.frame.midY), to: nil)
            let body = tile.convert(NSPoint(x: tile.bounds.midX, y: tile.bounds.midY), to: nil)
            XCTAssertTrue(minimize.isHidden)
            tile.mouseDown(with: try event(.leftMouseDown, at: slot, in: panel))
            tile.mouseUp(with: try event(.leftMouseUp, at: body, in: panel))
            tile.mouseEntered(with: try event(.mouseMoved, at: slot, in: panel))
            tile.layoutSubtreeIfNeeded()
            XCTAssertEqual(tile.subviews.map(\.frame), before)
            XCTAssertFalse(minimize.isHidden || minimize.isEnabled || menu.isHidden)
            XCTAssertEqual(close.isHidden, mode == .list)
            XCTAssertTrue(panel.content.hitTest(slot) === minimize)
            XCTAssertTrue(panel.content.visibleMinimizeTiles == [tile])
            XCTAssertTrue(tile.toolTip?.contains("_11.pages") == true)
            XCTAssertTrue(minimize.registeredDraggedTypes.isEmpty)
            minimize.performClick(nil)
            tile.mouseDown(with: try event(.leftMouseDown, at: body, in: panel))
            tile.mouseUp(with: try event(.leftMouseUp, at: slot, in: panel))
            tile.mouseExited(with: try event(.mouseMoved, at: body, in: panel))
            XCTAssertTrue(minimize.isHidden)
            XCTAssertTrue(panel.content.visibleMinimizeTiles.isEmpty)
        }
    }

    func testLiveStateControlsTheExactCommandIconAndAccessibleNameUntilRetirement() throws {
        _ = NSApplication.shared
        let panel = PreviewPanel()
        panel.content.onSelect = { _, _ in XCTFail("unexpected selection") }
        for mode in [PreviewMode.thumbnails, .list] {
            let tile = try makeTile(panel, mode: mode, visibility: .always)
            let button = try button("最小化窗口", in: tile)
            var commands = [String]()
            panel.content.onCommand = { info, command in
                XCTAssertEqual(info.windowID, tile.info.windowID)
                switch command {
                case .minimize: XCTAssertFalse(info.isMinimized); commands.append("minimize")
                case .restore: XCTAssertTrue(info.isMinimized); commands.append("restore")
                default: XCTFail("unexpected command")
                }
            }
            XCTAssertFalse(button.isHidden)
            XCTAssertTrue(button.acceptsFirstMouse(for: nil))
            let icon = try XCTUnwrap(button.image)
            tile.updateMinimizeState(false)
            XCTAssertEqual(tile.toolTip, "未命名窗口\n本屏")
            XCTAssertEqual(button.accessibilityLabel(), "最小化窗口")
            button.performClick(nil)
            tile.updateMinimizeState(true)
            XCTAssertEqual(tile.toolTip, "未命名窗口\n本屏 · 已最小化")
            XCTAssertNotEqual(try XCTUnwrap(button.image), icon)
            XCTAssertEqual(button.toolTip, "还原窗口")
            XCTAssertEqual(button.accessibilityLabel(), button.toolTip)
            // AppKit can report false for an unordered panel despite delivering the action.
            // Check the actual command instead, including that it was sent exactly once.
            _ = button.accessibilityPerformPress()
            XCTAssertEqual(commands, ["minimize", "restore"])
            tile.updateMinimizeState(nil)
            XCTAssertFalse(button.isEnabled)
            button.performClick(nil)
            tile.updateMinimizeState(false)
            XCTAssertEqual(button.accessibilityLabel(), "最小化窗口")
            XCTAssertFalse(tile.toolTip?.contains("已最小化") == true)
            panel.content.clear()
            tile.updateMinimizeState(true)
            XCTAssertTrue(panel.content.isEmpty && panel.content.visibleMinimizeTiles.isEmpty)
            XCTAssertTrue(button.isHidden && !button.isEnabled)
            XCTAssertNil(tile.toolTip)
            XCTAssertEqual(commands, ["minimize", "restore"])
        }
    }

    func testLiveUpdatesPreserveHitTargetsUntilReopen() throws {
        _ = NSApplication.shared
        let panel = PreviewPanel()
        let content = panel.content
        let rows = (1...3).map {
            WindowInfo(element: AXUIElementCreateApplication(pid_t(-$0)), windowID: CGWindowID($0),
                       pid: -1, title: "同名", isMinimized: $0 == 1)
        }
        func open(_ windows: [WindowInfo], mode: PreviewMode) {
            let groups = PreviewGroup.make(windows, local: 1, sort: .system, minimizedLast: true,
                                           displays: [PreviewDisplay(id: 1, name: "屏幕")]) { _ in 1 }
            let size = content.show(appName: "测试", groups: groups, placeholder: NSImage(),
                                    available: NSSize(width: 760, height: 480), mode: mode,
                                    size: .small, minimizeVisibility: .always)
            panel.setFrame(NSRect(origin: .zero, size: size), display: false)
            content.layoutSubtreeIfNeeded()
        }
        for mode in [PreviewMode.list, .thumbnails] {
            open(rows, mode: mode)
            XCTAssertEqual(content.isList, mode == .list)
            let tiles = content.visibleMinimizeTiles
            XCTAssertEqual(tiles.map(\.info.windowID), [2, 3, 1])
            let frames = tiles.map(\.frame)
            let centers = tiles.map { $0.convert(NSPoint(x: $0.bounds.midX, y: $0.bounds.midY), to: nil) }
            try XCTUnwrap(tiles.first).updateMinimizeState(true)
            try XCTUnwrap(tiles.last).updateMinimizeState(false)
            content.layoutSubtreeIfNeeded()
            XCTAssertEqual(content.windows.map(\.isMinimized), [true, false, false])
            XCTAssertEqual(content.visibleMinimizeTiles.map(\.frame), frames)
            for (point, tile) in zip(centers, tiles) { XCTAssertTrue(content.hitTest(point) === tile) }
            open([rows[0].withMinimized(false), rows[1].withMinimized(true), rows[2]], mode: mode)
            XCTAssertEqual(content.windows.map(\.windowID), [1, 3, 2])
        }
    }

    func testShortestPanelLeavesBothLabelsAndAdjacentActionsClear() throws {
        _ = NSApplication.shared
        let panel = PreviewPanel()
        for mode in [PreviewMode.list, .thumbnails, .automatic] {
            let tile = try makeTile(panel, mode: mode, visibility: .always, height: 92)
            let slot = try button("最小化窗口", in: tile).frame
            XCTAssertTrue(tile.bounds.contains(slot))
            for other in tile.subviews where other.frame != slot {
                XCTAssertFalse(slot.intersects(other.frame), "\(mode): \(other)")
            }
        }
    }
}
