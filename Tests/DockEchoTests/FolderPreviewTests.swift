import AppKit
import XCTest
@testable import DockEcho

final class FolderPreviewTests: XCTestCase {
    func makeFolder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.standardizedFileURL
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    func testFolderListsOnlyImmediateVisibleItemsInSelectedOrder() throws {
        let root = try makeFolder()
        let names = ["项目 10.txt", ".temporary", "项目 2.txt"]
        for (index, name) in names.enumerated() {
            let file = root.appendingPathComponent(name)
            try Data().write(to: file)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(42 - index))],
                                                   ofItemAtPath: file.path)
        }
        let child = root.appendingPathComponent("项目 1", isDirectory: true)
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: false)
        try Data().write(to: child.appendingPathComponent("nested"))
        let byName = try FolderListing.read(root, sortedBy: .name, showHidden: false)
        XCTAssertEqual(byName?.map(\.lastPathComponent), ["项目 1", "项目 2.txt", "项目 10.txt"])
        let byDate = try FolderListing.read(root, sortedBy: .modified, showHidden: true)
        XCTAssertEqual(byDate?.map(\.lastPathComponent), ["项目 1", "项目 10.txt", ".temporary", "项目 2.txt"])
        XCTAssertNil(try FolderListing.read(root.appendingPathComponent(names[0]), sortedBy: .added, showHidden: false))
        XCTAssertThrowsError(try FolderListing.read(root.appendingPathComponent("gone"), sortedBy: .name,
                                                     showHidden: false))
    }

    func testMissingDatesFallBackWithoutOverridingTheRequestedTimestamp() {
        let first = Date(timeIntervalSince1970: 10)
        let second = Date(timeIntervalSince1970: 20)
        let last = Date(timeIntervalSince1970: 30)
        XCTAssertEqual(FolderListing.date(for: .added, added: first, created: second, modified: last), first)
        XCTAssertEqual(FolderListing.date(for: .added, added: nil, created: second, modified: last), second)
        XCTAssertEqual(FolderListing.date(for: .added, added: nil, created: nil, modified: last), last)
        XCTAssertEqual(FolderListing.date(for: .modified, added: first, created: second, modified: last), last)
        XCTAssertEqual(FolderListing.date(for: .modified, added: first, created: second, modified: nil), second)
        for sort in FolderSort.allCases {
            XCTAssertEqual(FolderListing.date(for: sort, added: nil, created: nil, modified: nil), .distantPast)
        }
    }

    func testBackgroundLoaderSeparatesOptionsAndInvalidatesChangedDirectories() throws {
        let root = try makeFolder()
        let hidden = root.appendingPathComponent(".private")
        try Data().write(to: hidden)
        var reads = 0
        let loader = FolderListingLoader { url, sort, showHidden in
            XCTAssertFalse(Thread.isMainThread)
            reads += 1
            return try FolderListing.read(url, sortedBy: sort, showHidden: showHidden)
        }
        func load(_ sort: FolderSort, _ hidden: Bool) throws -> [URL] {
            let done = expectation(description: "listing")
            var result: Result<FolderListing?, Error>?
            _ = loader.load(root, sortedBy: sort, showHidden: hidden) {
                XCTAssertTrue(Thread.isMainThread)
                result = $0
                done.fulfill()
            }
            wait(for: [done], timeout: 3)
            // Enumeration can return /private/var for a /var fixture. Compare complete standardized URLs.
            return try XCTUnwrap(result?.get()).items.map(\.standardizedFileURL)
        }
        XCTAssertEqual(try load(.added, false), [])
        XCTAssertEqual(try load(.added, false), [])
        XCTAssertEqual(reads, 1)
        XCTAssertEqual(try load(.name, false), [])
        XCTAssertEqual(try load(.name, true), [hidden])
        let file = root.appendingPathComponent("计划.txt")
        try Data().write(to: file)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 45)], ofItemAtPath: root.path)
        XCTAssertEqual(Set(try load(.name, true)), [file, hidden])
        XCTAssertEqual(reads, 4)
    }

    @MainActor func testHoverReportsFolderAndAnchorForEachDockEdge() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let folder = try makeFolder()
        let item = DockItem(id: folder.path, url: folder, name: "下载", isRunning: false, kind: .folder)
        let dock = DockWindow()
        let root = try XCTUnwrap(dock.contentView as? DockRootView)
        for edge in [DockOrientation.bottom, .left, .right] {
            var hover: DockHover?
            dock.onHover = { hover = $0 }
            dock.update(items: [item], settings: DockSettings(orientation: edge), on: screen)
            root.layoutSubtreeIfNeeded()
            let bounds = root.icons.bounds
            let depth = root.icons.metrics.shelfThickness / 2
            let point: NSPoint
            switch edge {
            case .bottom: point = NSPoint(x: bounds.midX, y: depth)
            case .left: point = NSPoint(x: depth, y: bounds.midY)
            case .right: point = NSPoint(x: bounds.maxX - depth, y: bounds.midY)
            }
            let move = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: root.icons.convert(point, to: nil),
                modifierFlags: [], timestamp: 0, windowNumber: dock.windowNumber,
                context: nil, eventNumber: 1, clickCount: 0, pressure: 0))
            root.icons.mouseMoved(with: move)
            guard case .folder(let url, let target) = hover else {
                return XCTFail("Pinned folders need a preview target on \(edge)")
            }
            XCTAssertEqual(url, folder)
            XCTAssertEqual(target.orientation, edge)
            XCTAssertTrue(target.anchor.contains(dock.convertPoint(toScreen: move.locationInWindow)))
            root.icons.resetHover()
        }
    }
}
