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
}
