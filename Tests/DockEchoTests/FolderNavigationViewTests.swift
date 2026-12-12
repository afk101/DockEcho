import AppKit
import Carbon.HIToolbox
import XCTest
@testable import DockEcho

extension FolderPreviewTests {
    @MainActor func testFolderNavigationControlsAtMinimumWidthAndFocusOwnership() throws {
        _ = NSApplication.shared
        let root = try makePreviewFolder()
        let parent = try newSubfolder("上一层", in: root)
        let folder = try newSubfolder(String(repeating: "长名字", count: 16), in: parent)
        let child = try newSubfolder("子目录", in: folder)
        let listing = try readLevel(FolderLocation(root: folder))
        let panel = FolderPreviewPanel()
        panel.setContentSize(NSSize(width: FolderPanelMetrics.minimumWidth, height: 98))
        let view = panel.content, table = view.table
        var steps: [FolderStep] = []
        table.onNavigate = { steps.append($0) }
        view.show(folder: folder, items: listing.items, sort: .name, level: listing.level, parents: [root, parent])
        view.layoutSubtreeIfNeeded()
        let buttons = view.subviews.compactMap { $0 as? FolderButton }
        XCTAssertEqual(buttons.count, 3)
        for button in buttons {
            XCTAssertFalse(button.isHidden)
            XCTAssertTrue(view.bounds.contains(button.frame))
            XCTAssertFalse(try XCTUnwrap(button.accessibilityLabel()).isEmpty)
            let center = NSPoint(x: button.frame.midX, y: button.frame.midY)
            XCTAssertTrue(view.hitTest(center) === button)
        }
        let caption = try XCTUnwrap(view.subviews.compactMap { $0 as? NSTextField }.first { $0.toolTip == folder.path })
        XCTAssertEqual(caption.lineBreakMode, .byTruncatingMiddle)
        XCTAssertFalse(buttons.contains { $0.frame.intersects(caption.frame) })
        let cell = try XCTUnwrap(table.view(atColumn: 0, row: 0, makeIfNecessary: true) as? NSTableCellView)
        cell.layoutSubtreeIfNeeded()
        let actions = cell.subviews.compactMap { $0 as? FolderButton }.filter { !$0.isHidden }
        XCTAssertEqual(actions.count, 2)
        for button in actions {
            XCTAssertTrue(cell.bounds.contains(button.frame))
            XCTAssertFalse(button.frame.intersects(try XCTUnwrap(cell.textField).frame))
            let center = button.convert(NSPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
            XCTAssertTrue(view.hitTest(center) === button)
        }
        table.selectVisibleRow()
        try sendFileKey(panel, kVK_RightArrow)
        try sendFileKey(panel, kVK_LeftArrow)
        XCTAssertTrue(steps.isEmpty)
        try XCTUnwrap(actions.first { $0.toolTip?.contains("进入") == true }).performClick(nil)
        XCTAssertFalse(table.ownsKeyboard || panel.isVisible || panel.isKeyWindow)
        let back = try XCTUnwrap(buttons.first { $0.toolTip?.contains("上一层") == true })
        let first = try XCTUnwrap(buttons.first { $0.toolTip?.contains("起始文件夹") == true })
        back.performClick(nil)
        first.performClick(nil)
        XCTAssertEqual(steps, [.child(child), .parent, .root])
        steps.removeAll()
        try focusFolderList(panel)
        try sendFileKey(panel, kVK_RightArrow, repeatKey: true)
        try sendFileKey(panel, kVK_LeftArrow, flags: [.shift])
        XCTAssertTrue(steps.isEmpty)
        table.selectVisibleRow()
        try sendFileKey(panel, kVK_RightArrow)
        try sendFileKey(panel, kVK_LeftArrow)
        XCTAssertEqual(steps, [.child(child), .parent])
        view.setPreviewing(true)
        XCTAssertTrue(buttons.allSatisfy(\.isHidden))
        try sendFileKey(panel, kVK_LeftArrow)
        try sendFileKey(panel, kVK_RightArrow)
        XCTAssertEqual(steps.count, 2)
        view.setPreviewing(false)
        for loading in [true, false] {
            view.show(folder: child, items: loading ? nil : [], sort: .name, parents: [root, folder], loading: loading)
            view.layoutSubtreeIfNeeded()
            XCTAssertTrue(table.ownsKeyboard)
            try sendFileKey(panel, kVK_LeftArrow)
        }
        XCTAssertEqual(steps, [.child(child), .parent, .parent, .parent])
        view.clear()
        XCTAssertFalse(table.ownsKeyboard)
        XCTAssertTrue(back.isHidden && first.isHidden)
        XCTAssertNil(back.toolTip)
        XCTAssertNil(first.toolTip)
        XCTAssertNil(caption.toolTip)
        XCTAssertNil(table.level)
    }

    @MainActor func testFolderRestoresOnlyListedIdentityEvenAfterResorting() throws {
        _ = NSApplication.shared
        let root = try makePreviewFolder()
        for i in 0..<26 { try Data().write(to: root.appendingPathComponent("A \(i).txt")) }
        let child = try newSubfolder("Z 目标", in: root)
        let listing = try readLevel(FolderLocation(root: root))
        let original = try XCTUnwrap(listing.level?.entry(child))
        let panel = FolderPreviewPanel()
        panel.setContentSize(NSSize(width: 245, height: 206))
        let view = panel.content, table = view.table
        func reload(_ listing: FolderListing) {
            view.show(folder: root, items: listing.items, sort: .name, level: listing.level)
            view.layoutSubtreeIfNeeded()
        }
        reload(listing)
        try focusFolderList(panel)
        try sendFileKey(panel, kVK_End)
        XCTAssertEqual(table.items[table.selectedRow], child)
        let position = table.visibleRect
        XCTAssertGreaterThan(position.minY, 0)
        reload(listing)
        table.restore(original, origin: position.origin)
        XCTAssertEqual(table.visibleRect, position)
        XCTAssertEqual(table.items[table.selectedRow], child)
        try Data().write(to: root.appendingPathComponent("01.txt"))
        reload(try readLevel(FolderLocation(root: root)))
        table.restore(original, origin: position.origin)
        XCTAssertEqual(table.items[table.selectedRow], child)
        try FileManager.default.moveItem(at: child, to: root.appendingPathComponent("旧"))
        _ = try newSubfolder(child.lastPathComponent, in: root)
        reload(try readLevel(FolderLocation(root: root)))
        table.restore(original, origin: position.origin)
        XCTAssertEqual(table.selectedRow, -1)
        view.clear()
    }
}
