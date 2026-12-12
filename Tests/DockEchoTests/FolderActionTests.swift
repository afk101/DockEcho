import AppKit
import Carbon.HIToolbox
import XCTest
@testable import DockEcho

extension FolderPreviewTests {
    @MainActor func testOffscreenClicksDragReceiverAndVanishedItem() throws {
        _ = NSApplication.shared
        let root = try makeFolder()
        let a = root.appendingPathComponent("A", isDirectory: true)
        let b = root.appendingPathComponent("B", isDirectory: true)
        for folder in [a, b] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false) }
        let first = a.appendingPathComponent("同名 #1.txt")
        let last = b.appendingPathComponent(first.lastPathComponent)
        let bytes = Data("保留原件".utf8)
        try Data("另一个目录".utf8).write(to: first)
        try bytes.write(to: last)
        let rows = (0..<24).map { b.appendingPathComponent("第 \($0) 项", isDirectory: false) } + [last]
        let panel = FolderPreviewPanel()
        panel.setFrame(NSRect(x: 0, y: 0, width: 240, height: 170), display: false)
        let view = panel.content, table = view.table
        view.show(folder: a, items: [first], sort: .name)
        view.layoutSubtreeIfNeeded()
        view.show(folder: b, items: rows, sort: .added)
        view.layoutSubtreeIfNeeded()
        table.scrollRowToVisible(rows.count - 1)
        view.layoutSubtreeIfNeeded()
        let cell = try XCTUnwrap(table.view(atColumn: 0, row: rows.count - 1, makeIfNecessary: true) as? NSTableCellView)
        cell.layoutSubtreeIfNeeded()
        let name = try XCTUnwrap(cell.textField)
        let reveal = try XCTUnwrap(cell.subviews.compactMap { $0 as? NSButton }.first)
        func center(_ target: NSView) -> NSPoint {
            target.convert(NSPoint(x: target.bounds.midX, y: target.bounds.midY), to: nil)
        }
        let point = center(name)
        XCTAssertTrue(view.hitTest(point) === table)
        XCTAssertTrue(view.hitTest(center(reveal)) === reveal, "\(String(describing: view.hitTest(center(reveal))))")
        func mouse(_ type: NSEvent.EventType, dx: CGFloat = 0) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: NSPoint(x: point.x + dx, y: point.y),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }
        var received: [FolderCommand] = []
        var command = expectation(description: "open")
        table.onCommand = { action, url in
            XCTAssertEqual(url, last)
            received.append(action)
            command.fulfill()
        }
        table.mouseDown(with: try mouse(.leftMouseDown))
        table.mouseUp(with: try mouse(.leftMouseUp))
        wait(for: [command], timeout: 2)
        XCTAssertEqual(received, [.open])
        command = expectation(description: "reveal")
        reveal.performClick(nil)
        wait(for: [command], timeout: 2)
        XCTAssertEqual(received, [.open, .reveal])

        for flags in [NSEvent.ModifierFlags(), .command] {
            command = expectation(description: "keyboard action")
            table.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: "\r",
                charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: UInt16(kVK_Return))))
            wait(for: [command], timeout: 2)
        }
        XCTAssertEqual(received, [.open, .reveal, .open, .reveal])
        received.removeAll()

        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let delivered = expectation(description: "file reference")
        var dragCount = 0
        table.startDrag = { item, event, source in
            dragCount += 1
            XCTAssertEqual(event.type, .leftMouseDragged)
            XCTAssertEqual(source.operation, .copy)
            guard let reference = item.item as? NSPasteboardItem else { return XCTFail("Missing file reference") }
            XCTAssertEqual(reference.types, [.fileURL])
            XCTAssertTrue(board.writeObjects([reference]))
            delivered.fulfill()
        }
        table.mouseDown(with: try mouse(.leftMouseDown))
        table.mouseDragged(with: try mouse(.leftMouseDragged, dx: 1))
        XCTAssertEqual(dragCount, 0)
        table.mouseDragged(with: try mouse(.leftMouseDragged, dx: 10))
        wait(for: [delivered], timeout: 2)
        table.mouseUp(with: try mouse(.leftMouseUp))
        let urls = try XCTUnwrap(board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])
        XCTAssertEqual(urls, [last])
        let copy = root.appendingPathComponent("接收端副本.txt")
        try FileManager.default.copyItem(at: urls[0], to: copy)
        XCTAssertEqual(try Data(contentsOf: copy), bytes)
        XCTAssertEqual(try Data(contentsOf: last), bytes)
        XCTAssertEqual(try Data(contentsOf: first), Data("另一个目录".utf8))
        XCTAssertTrue(received.isEmpty)

        try FileManager.default.moveItem(at: last, to: b.appendingPathComponent("已改名.txt"))
        for drag in [false, true] {
            let missing = expectation(description: "stale item refused")
            table.onUnavailable = { missing.fulfill() }
            table.mouseDown(with: try mouse(.leftMouseDown))
            if drag { table.mouseDragged(with: try mouse(.leftMouseDragged, dx: 10)) }
            else { table.mouseUp(with: try mouse(.leftMouseUp)) }
            wait(for: [missing], timeout: 2)
        }
        XCTAssertTrue(received.isEmpty)
        XCTAssertEqual(dragCount, 1)
        XCTAssertFalse(panel.isVisible)
    }
}
