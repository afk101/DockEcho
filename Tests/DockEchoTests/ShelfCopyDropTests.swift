import AppKit
import XCTest
@testable import DockEcho

@MainActor
final class ShelfCopyDropTests: XCTestCase {
    private func copy(_ f: TrayCopyFixture, enabled: Bool = true) throws -> PinSetCopy {
        _ = NSApplication.shared
        let target = try ShelfFolder(f.folder("交付"))
        XCTAssertTrue(ShelfFolders(enabled: true, folders: [target], copyOnDrop: enabled)
            .save(replacing: ShelfFolders(), in: f.defaults))
        return try PinSetCopy(PinSetStore(defaults: f.defaults), systemPin: TrashMenuConstants.finderURL, running: [])
    }

    private func drag(_ urls: [URL], to copy: PinSetCopy) throws -> FileDrag {
        let drag = FileDrag()
        drag.draggingDestinationWindow = copy.window
        let index = try XCTUnwrap(copy.icons.items.firstIndex { $0.shelf != nil })
        drag.draggingLocation = try copy.event(.leftMouseDragged, index: index).locationInWindow
        XCTAssertTrue(drag.draggingPasteboard.writeObjects(urls as [NSURL]))
        return drag
    }

    func testNegotiatesOnlyCopyAndRechecksFilesAtRelease() throws {
        let f = try TrayCopyFixture()
        let host = try copy(f)
        defer { host.host.copiesHidden = true }
        let file = try f.file()
        let sender = try drag([file], to: host)
        defer { sender.draggingPasteboard.releaseGlobally() }
        for mask in [NSDragOperation.move, .generic, .link] {
            sender.draggingSourceOperationMask = mask
            XCTAssertEqual(host.icons.draggingUpdated(sender), [])
        }
        sender.draggingSourceOperationMask = [.move, .copy]
        XCTAssertEqual(host.icons.draggingEntered(sender), .copy)
        XCTAssertTrue(host.icons.holdsShelfOpen)
        XCTAssertEqual(host.icons.draggingUpdated(sender), .copy)
        try FileManager.default.moveItem(at: file, to: f.root.appendingPathComponent("原件"))
        try Data([6]).write(to: file)
        XCTAssertFalse(host.icons.performDragOperation(sender))
        XCTAssertFalse(host.icons.holdsShelfOpen)
        XCTAssertTrue(host.icons.fileTray.tray.store.items.isEmpty)
    }
}

extension ShelfCopyDropTests {
    func testNoSystemFolderDisabledStaleWrongWindowOrMixedDrops() throws {
        let f = try TrayCopyFixture()
        let host = try copy(f, enabled: false)
        defer { host.host.copiesHidden = true }
        let icons = host.icons
        icons.presentShelfCopy = { _, _ in XCTFail("unexpected confirmation") }
        let file = try f.file()
        let sender = try drag([file], to: host)
        let board = sender.draggingPasteboard
        defer { board.releaseGlobally() }
        let old = try XCTUnwrap(ShelfFolders.load(f.defaults))
        XCTAssertEqual(icons.draggingEntered(sender), [])
        var next = old
        next.copyOnDrop = true
        XCTAssertTrue(next.save(replacing: old, in: f.defaults))
        sender.draggingDestinationWindow = nil
        XCTAssertEqual(icons.draggingUpdated(sender), [])
        sender.draggingDestinationWindow = host.window
        XCTAssertEqual(icons.draggingUpdated(sender), .copy)
        XCTAssertTrue(old.save(replacing: next, in: f.defaults))
        XCTAssertTrue(next.save(replacing: old, in: f.defaults))
        XCTAssertEqual(icons.draggingUpdated(sender), [])
        XCTAssertFalse(icons.performDragOperation(sender))
        icons.draggingEnded(sender)
        sender.draggingSequenceNumber += 1
        XCTAssertEqual(icons.draggingEntered(sender), .copy)
        board.clearContents()
        XCTAssertTrue(board.writeObjects([file as NSURL, try f.folder("拒绝目录") as NSURL]))
        XCTAssertFalse(icons.performDragOperation(sender))
        XCTAssertEqual(icons.draggingUpdated(sender), [])
        board.clearContents()
        XCTAssertTrue(board.writeObjects([file as NSURL]))
        let index = try XCTUnwrap(icons.items.firstIndex { $0.shelf != nil })
        var system = icons.items
        system[index].shelf = nil
        icons.draggingEnded(sender)
        icons.configure(items: system, settings: DockSettings())
        sender.draggingSequenceNumber += 1
        XCTAssertEqual(icons.draggingEntered(sender), [])
        XCTAssertFalse(icons.performDragOperation(sender))
    }

    func testActualCopyTileToReviewCancelThenConfirmWithOneCollision() throws {
        let f = try TrayCopyFixture()
        let host = try copy(f)
        defer { host.host.copiesHidden = true }
        let icons = host.icons
        let dir = try XCTUnwrap(icons.items.compactMap(\.shelf).first?.url)
        let file = try f.file("正文.txt")
        let duplicate = try f.file("封面.png")
        let existing = dir.appendingPathComponent("封面.png")
        try Data([77]).write(to: existing, options: .withoutOverwriting)
        let sender = try drag([file, duplicate], to: host)
        defer { sender.draggingPasteboard.releaseGlobally() }
        var review: ShelfCopyPanel?
        let display = host.window.displayID
        icons.presentShelfCopy = { panel, screen in
            XCTAssertEqual(ScreenGeometry.displayID(screen), display)
            review = panel
        }
        defer { review?.close() }
        func open() throws -> LaunchGroupUI {
            sender.draggingSequenceNumber += 1
            XCTAssertEqual(icons.draggingEntered(sender), .copy)
            XCTAssertTrue(icons.performDragOperation(sender))
            XCTAssertFalse(icons.performDragOperation(sender))
            icons.draggingEnded(sender)
            XCTAssertFalse(icons.holdsShelfOpen)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), ["封面.png"])
            let ui = LaunchGroupUI(window: try XCTUnwrap(review))
            ui.settle()
            return ui
        }
        try open().click("取消")
        let ui = try open()
        try ui.click("只复制")
        ui.waitForCopy { ui.controls(NSButton.self).contains { $0.title == "完成" } }
        XCTAssertTrue(ui.controls(NSTextField.self).contains { $0.stringValue == "成功 1 · 跳过 1 · 失败 0" })
        XCTAssertEqual(try Data(contentsOf: existing), Data([77]))
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent("正文.txt")), Data([255, 0, 65]))
        for url in [file, duplicate] { XCTAssertEqual(try Data(contentsOf: url), Data([255, 0, 65])) }
        XCTAssertTrue(icons.fileTray.tray.store.items.isEmpty)
    }
}
