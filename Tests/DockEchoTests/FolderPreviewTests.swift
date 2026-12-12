import AppKit
import XCTest
@testable import DockEcho

final class FolderPreviewTests: XCTestCase {
    private func makeFolder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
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
