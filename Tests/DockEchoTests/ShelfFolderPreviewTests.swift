import AppKit
import XCTest
@testable import DockEcho

extension FolderPreviewTests {
    @MainActor private func shelfHover(_ root: URL, in defaults: UserDefaults) throws -> HoverTarget {
        _ = NSApplication.shared
        let shelf = ShelfFolders(enabled: true, folders: [try ShelfFolder(root)])
        XCTAssertTrue(shelf.save(replacing: ShelfFolders(), in: defaults))
        let item = try XCTUnwrap(DockModel.addingShelf(shelf, to: [], visible: true).first)
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let frame = screen.visibleFrame
        let anchor = NSRect(x: frame.midX, y: frame.minY, width: 48, height: 64)
        return HoverTarget(bundleID: item.id, anchor: anchor, screen: screen, orientation: .bottom, pinnedItem: item)
    }

    @MainActor func testShelfHoverKeepsOneLevelAndNavigationBoundEvenWhenThePathIsReplaced() throws {
        let f = try TrayCopyFixture()
        let root = try f.folder("资料"), child = try f.folder("资料/项目")
        let file = try f.file(in: "资料/项目")
        let target = try shelfHover(root, in: f.defaults)
        let privacy = PreviewPrivacy(defaults: f.defaults)
        var shown = [FolderPreviewPanel]()
        let controller = FolderPreviewController(defaults: f.defaults, privacy: privacy,
            load: { _, _, _, _, _ in XCTFail("unbound cache"); return Task {} },
            present: { shown.append($0) }, perform: { _, _ in XCTFail("stale command"); return false },
            mouseLocation: { NSPoint(x: target.anchor.midX, y: target.anchor.midY) })
        defer { controller.hideNow() }
        controller.preferences.enabled = true
        controller.preferences.delay = 0
        controller.hover(.folder(root, target))
        untilFileState("single-level list") { shown.count == 1 }
        let table = try XCTUnwrap(shown.first?.content.table)
        XCTAssertEqual(table.items, [child])
        XCTAssertNil(table.level?.child(child))
        XCTAssertTrue(try XCTUnwrap(table.level).available(child))
        table.onNavigate?(.child(child))
        XCTAssertEqual(table.items, [child])
        controller.preferences.browseSubfolders = true
        XCTAssertTrue(table.items.isEmpty)
        controller.hover(.folder(root, target))
        untilFileState("navigable list") { table.items == [child] }
        table.onNavigate?(.child(child))
        untilFileState("nested files") { table.items == [file] }
        let level = try XCTUnwrap(table.level)
        let moved = f.root.appendingPathComponent("改名")
        try FileManager.default.moveItem(at: root, to: moved)
        _ = try f.folder("资料")
        try FileManager.default.moveItem(at: moved.appendingPathComponent("项目"), to: child)
        XCTAssertFalse(level.available(file))
        table.onCommand?(.reveal, file)
        XCTAssertTrue(table.items.isEmpty)
        controller.hover(.folder(root, target))
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        XCTAssertEqual(shown.count, 2)
        XCTAssertTrue(table.items.isEmpty)
    }

    @MainActor func testShelfDelayedReadCannotReturnAfterPrivacyOrCatalogChange() throws {
        for privacyChange in [true, false] {
            let f = try TrayCopyFixture()
            let root = try f.folder("机密")
            _ = try f.file(in: "机密")
            let target = try shelfHover(root, in: f.defaults)
            let privacy = PreviewPrivacy(defaults: f.defaults)
            let reading = expectation(description: "listing ready")
            let returned = expectation(description: "released stale read")
            let resume = DispatchSemaphore(value: 0)
            let controller = FolderPreviewController(defaults: f.defaults, privacy: privacy, readLevel: { location, sort, hidden, files in
                let listing = try location.read(sortedBy: sort, showHidden: hidden, previewFiles: files)
                reading.fulfill()
                XCTAssertEqual(resume.wait(timeout: .now() + 3), .success)
                returned.fulfill()
                return listing
            }, present: { _ in XCTFail("stale panel") },
               mouseLocation: { NSPoint(x: target.anchor.midX, y: target.anchor.midY) })
            controller.preferences.enabled = true
            controller.preferences.delay = 0
            controller.hover(.folder(root, target))
            wait(for: [reading], timeout: 2)
            if privacyChange {
                privacy.presentationProtected = true
                privacy.presentationProtected = false
            } else {
                let shelf = try XCTUnwrap(ShelfFolders.load(f.defaults))
                XCTAssertTrue(ShelfFolders().save(replacing: shelf, in: f.defaults))
                XCTAssertTrue(shelf.save(replacing: ShelfFolders(), in: f.defaults))
            }
            resume.signal()
            wait(for: [returned], timeout: 2)
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            controller.hideNow()
        }
    }
}
