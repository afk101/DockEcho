import AppKit
import XCTest
@testable import DockEcho

/// Exercise presentation and layout without taking focus from the user's current app.
private final class OffscreenTray: FileTray {
    var presentations = 0
    override func makeKeyAndOrderFront(_ sender: Any?) { presentations += 1 }
}

/// A receiver independent of DockEcho. Only copy the synthetic text samples into the test folder.
private func receiveCopies(_ board: NSPasteboard, in directory: URL) throws -> [URL] {
    let urls = try XCTUnwrap(board.readObjects(forClasses: [NSURL.self],
        options: [.urlReadingFileURLsOnly: true]) as? [URL])
    for (index, url) in urls.enumerated() {
        try FileManager.default.copyItem(at: url, to: directory.appendingPathComponent("\(index).txt"))
    }
    return urls
}

final class FileTrayPanelTests: XCTestCase {
    @MainActor func testSharedPanelsCopySelectionAndNeverTouchOriginals() throws {
        _ = NSApplication.shared
        let suite = "DockEcho.TrayPanel." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = FileTrayStore()
        let a = OffscreenTray(store: store, defaults: defaults)
        let b = OffscreenTray(store: store, defaults: defaults)
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let drag = FileDrag()
        let board = drag.draggingPasteboard
        defer { board.releaseGlobally() }
        let fm = FileManager.default
        let root = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent(".build")
            .appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        func sample(_ folder: String, _ name: String) throws -> URL {
            let parent = root.appendingPathComponent("春季发布会").appendingPathComponent(folder)
            try fm.createDirectory(at: parent, withIntermediateDirectories: true)
            let url = parent.appendingPathComponent(name)
            try folder.write(to: url, atomically: true, encoding: .utf8)
            return url
        }
        let left = try sample("设计组", "评审纪要.txt")
        let right = try sample("文案组", "评审纪要.txt")
        let long = try sample("设计组", String(repeating: "春季活动视觉方案及物料清单", count: 4) + "终稿.txt")
        let old = try sample("设计组", "旧版需求.txt")
        let more = try sample("文案组", "邀请函 初稿.txt")
        XCTAssertTrue(board.writeObjects([left as NSURL, long as NSURL]))
        a.show(on: screen)
        XCTAssertEqual(a.presentations, 0)
        XCTAssertEqual(a.tray.draggingEntered(drag), [])
        defaults.set(true, forKey: "fileTrayEnabled")
        defaults.set(false, forKey: "openFilesOnDrop")
        a.show(on: screen)
        XCTAssertEqual(a.presentations, 1)
        XCTAssertTrue(a.tray.registeredDraggedTypes.contains(.fileURL))
        drag.draggingSourceOperationMask = .move
        XCTAssertFalse(a.tray.performDragOperation(drag))
        drag.draggingSourceOperationMask = .copy
        XCTAssertEqual(a.tray.draggingEntered(drag), .copy)
        XCTAssertTrue(a.tray.performDragOperation(drag))
        a.hide()
        b.show(on: screen)
        let table = b.tray.table
        XCTAssertEqual(table.numberOfRows, 2)
        board.clearContents()
        XCTAssertTrue(board.writeObjects([right, old, left, more, more.deletingLastPathComponent()] as [NSURL]))
        XCTAssertEqual(b.tray.draggingEntered(drag), .copy)
        XCTAssertTrue(b.tray.performDragOperation(drag))
        XCTAssertEqual(a.tray.table.numberOfRows, 6)
        XCTAssertEqual(table.numberOfRows, 6)
        b.hide()
        try fm.moveItem(at: old, to: root.appendingPathComponent("已归档.txt"))
        b.show(on: screen)
        XCTAssertEqual(b.presentations, 2)
        XCTAssertFalse(a.isVisible || b.isVisible)
        XCTAssertFalse(table.canDragRows(with: [0, 3], at: .zero))
        XCTAssertNil(b.tray.tableView(table, pasteboardWriterForRow: 3))
        let stale = try XCTUnwrap(table.view(atColumn: 0, row: 3, makeIfNecessary: true) as? NSTableCellView)
        XCTAssertTrue(stale.textField?.stringValue.contains("已失效") == true)
        let name = try XCTUnwrap(table.view(atColumn: 0, row: 1, makeIfNecessary: true) as? NSTableCellView)
        XCTAssertEqual(name.toolTip, long.standardizedFileURL.path)

        table.selectRowIndexes([0, 2], byExtendingSelection: false)
        try verifyCopies(from: table, expected: [left, right], in: root)
        try verifyLayout(b)
        defaults.set(false, forKey: "fileTrayEnabled")
        XCTAssertFalse(table.canDragRows(with: [0], at: .zero))
        XCTAssertNil(b.tray.tableView(table, pasteboardWriterForRow: 0))
        XCTAssertFalse(a.tray.performDragOperation(drag))
        defaults.set(true, forKey: "fileTrayEnabled")
        let delete = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
            modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: "\u{7f}",
            charactersIgnoringModifiers: "\u{7f}", isARepeat: false, keyCode: 51))
        XCTAssertTrue(b.tray.removeButton.performKeyEquivalent(with: delete))
        XCTAssertEqual(a.tray.table.numberOfRows, 4)
        let selectAll = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
            modifierFlags: .command, timestamp: 0, windowNumber: 0, context: nil, characters: "a",
            charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0))
        XCTAssertTrue(table.performKeyEquivalent(with: selectAll))
        XCTAssertEqual(table.numberOfSelectedRows, 4)
        a.tray.clearButton.performClick(nil)
        XCTAssertEqual(table.numberOfRows, 0)
        XCTAssertFalse(b.tray.removeButton.isEnabled || b.tray.clearButton.isEnabled)
        try snapshot(b, size: FileTrayConstants.minimumSize, appearance: .aqua, name: "empty")
        for url in [left, long, right, more] {
            XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), url.deletingLastPathComponent().lastPathComponent)
        }
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("已归档.txt"), encoding: .utf8), "设计组")
    }

    @MainActor private func verifyCopies(from table: NSTableView, expected: [URL], in root: URL) throws {
        XCTAssertTrue(table.canDragRows(with: table.selectedRowIndexes, at: .zero))
        XCTAssertEqual(FileTrayConstants.exportOperation, .copy)
        let outbound = NSPasteboard.withUniqueName()
        defer { outbound.releaseGlobally() }
        let writers = try table.selectedRowIndexes.map {
            try XCTUnwrap(table.dataSource?.tableView?(table, pasteboardWriterForRow: $0))
        }
        XCTAssertTrue(outbound.writeObjects(writers))
        let received = try receiveCopies(outbound, in: root)
        XCTAssertEqual(received.map(\.path), expected.map(\.standardizedFileURL.path))
        for (index, url) in received.enumerated() {
            XCTAssertEqual(try Data(contentsOf: url), try Data(contentsOf: root.appendingPathComponent("\(index).txt")))
        }
    }

    @MainActor private func verifyLayout(_ panel: FileTray) throws {
        let table = panel.tray.table
        try snapshot(panel, size: FileTrayConstants.minimumSize, appearance: .darkAqua, name: "compact-dark")
        XCTAssertLessThan(table.visibleRect.height, table.rect(ofRow: 5).maxY)
        table.scrollRowToVisible(5)
        XCTAssertTrue(table.visibleRect.intersects(table.rect(ofRow: 5)))
        table.scrollRowToVisible(0)
        try snapshot(panel, size: FileTrayConstants.initialSize, appearance: .darkAqua, name: "dark")
        try snapshot(panel, size: FileTrayConstants.initialSize, appearance: .aqua, name: "light")
    }

    @MainActor private func snapshot(_ panel: FileTray, size: NSSize, appearance: NSAppearance.Name,
                                     name: String) throws {
        panel.appearance = NSAppearance(named: appearance)
        panel.setContentSize(size)
        let view = panel.tray
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(view.bounds.size, size)
        for row in view.table.selectedRowIndexes {
            let rowView = try XCTUnwrap(view.table.rowView(atRow: row, makeIfNecessary: true))
            XCTAssertTrue(rowView.isSelected)
        }
        XCTAssertTrue(view.bounds.contains(view.removeButton.convert(view.removeButton.bounds, to: view)))
        XCTAssertTrue(view.bounds.contains(view.clearButton.convert(view.clearButton.bounds, to: view)))
        guard ProcessInfo.processInfo.environment["DOCKECHO_TRAY_PREVIEWS"] == "1" else { return }
        let destination = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".build/tray-previews", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let frame = try XCTUnwrap(view.superview)
        frame.layoutSubtreeIfNeeded()
        frame.displayIfNeeded()
        let rep = try XCTUnwrap(frame.bitmapImageRepForCachingDisplay(in: frame.bounds))
        frame.effectiveAppearance.performAsCurrentDrawingAppearance {
            // The first offscreen pass realizes the inset table's selection layers.
            frame.cacheDisplay(in: frame.bounds, to: rep)
            frame.cacheDisplay(in: frame.bounds, to: rep)
        }
        let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try data.write(to: destination.appendingPathComponent(name + ".png"))
    }
}
