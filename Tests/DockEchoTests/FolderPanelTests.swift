import AppKit
import Carbon.HIToolbox
import XCTest
@testable import DockEcho

final class FolderPanelTests: XCTestCase {
    @MainActor func testPlacementIsOnScreenAndClearOfAllThreeDockEdges() throws {
        let bounds = NSRect(x: -340, y: 100, width: 280, height: 210)
        for (edge, anchor) in [(DockOrientation.bottom, NSRect(x: -340, y: 100, width: 50, height: 64)),
                               (.left, NSRect(x: -340, y: 250, width: 64, height: 50)),
                               (.right, NSRect(x: -124, y: 100, width: 64, height: 50))] {
            for count in [0, 1, 5_000] {
                let frame = try XCTUnwrap(FolderPreviewPanel.frame(visible: bounds, anchor: anchor, edge: edge, count: count))
                XCTAssertTrue(bounds.contains(frame))
                XCTAssertFalse(frame.intersects(anchor))
                XCTAssertGreaterThanOrEqual(frame.height, FolderPanelMetrics.header + FolderPanelMetrics.row)
            }
            XCTAssertNil(FolderPreviewPanel.frame(visible: anchor, anchor: anchor, edge: edge, count: 1))
        }
    }

    @MainActor func testCompactPanelScrollsToLastRowAndClearsOldSelection() throws {
        _ = NSApplication.shared
        let panel = FolderPreviewPanel()
        XCTAssertFalse(panel.isVisible)
        XCTAssertFalse(panel.isMainWindow)
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
        XCTAssertTrue(panel.becomesKeyOnlyIfNeeded)
        XCTAssertNotNil(panel.content.maskImage)
        let frame = try XCTUnwrap(FolderPreviewPanel.frame(visible: NSRect(x: 0, y: 0, width: 270, height: 245),
            anchor: NSRect(x: 12, y: 0, width: 50, height: 52), edge: .bottom, count: 200))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("下载", isDirectory: true)
        let rows = (1...200).map { folder.appendingPathComponent("项目 \($0) " + String(repeating: "长文件名", count: 8) + ".pdf", isDirectory: false) }
        panel.setFrame(frame, display: false)
        let view = panel.content, table = view.table
        view.show(folder: folder, items: rows, sort: .added)
        view.layoutSubtreeIfNeeded()
        XCTAssertTrue(view.scroll.hasVerticalScroller)
        XCTAssertEqual(table.numberOfRows, 200)
        XCTAssertFalse(table.visibleRect.contains(table.rect(ofRow: 199)))
        func press(_ key: Int) throws {
            table.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "",
                isARepeat: false, keyCode: UInt16(key))))
        }
        try press(kVK_PageDown)
        XCTAssertGreaterThan(table.selectedRow, 0)
        try press(kVK_End)
        XCTAssertEqual(table.selectedRow, 199)
        XCTAssertTrue(table.visibleRect.contains(table.rect(ofRow: 199)))
        let cell = try XCTUnwrap(table.view(atColumn: 0, row: 199, makeIfNecessary: true) as? NSTableCellView)
        XCTAssertEqual(cell.textField?.stringValue, rows.last?.lastPathComponent)
        XCTAssertEqual(cell.textField?.lineBreakMode, .byTruncatingMiddle)
        XCTAssertEqual(cell.toolTip, rows.last?.path)
        try press(kVK_Home)
        XCTAssertEqual(table.selectedRow, 0)
        XCTAssertTrue(table.visibleRect.contains(table.rect(ofRow: 0)))
        let wheel = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                                         wheel1: -10_000, wheel2: 0, wheel3: 0))
        view.scroll.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: wheel)))
        RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        XCTAssertTrue(table.visibleRect.contains(table.rect(ofRow: 199)), "\(table.visibleRect)")
        view.show(folder: folder, items: [], sort: .name)
        XCTAssertEqual(table.numberOfRows, 0)
        XCTAssertTrue(view.scroll.isHidden)
        let labels = view.subviews.compactMap { $0 as? NSTextField }
        XCTAssertTrue(labels.contains { !$0.isHidden && $0.stringValue == "没有可显示的项目" })
        view.show(folder: folder, items: nil, sort: .name)
        XCTAssertTrue(labels.contains { !$0.isHidden && $0.stringValue == "无法读取此文件夹" })
        view.show(folder: folder, items: rows, sort: .modified)
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(table.selectedRow, -1)
        XCTAssertTrue(table.visibleRect.contains(table.rect(ofRow: 0)))
        view.clear()
        XCTAssertTrue(table.items.isEmpty)
        XCTAssertFalse(panel.isVisible)
    }
}
