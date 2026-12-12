import Foundation
import XCTest
@testable import DockEcho

extension FolderPreviewTests {
    func newSubfolder(_ name: String, in root: URL) throws -> URL {
        let url = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    func readLevel(_ location: FolderLocation, hidden: Bool = false, previews: Bool = false,
                   sort: FolderSort = .name) throws -> FolderListing {
        let listing = try location.read(sortedBy: sort, showHidden: hidden, previewFiles: previews)
        return try XCTUnwrap(listing)
    }

    func testLevelImmediateChildrenNaturalAndDateSortHiddenEmptyLongPaths() throws {
        let root = try makePreviewFolder()
        let first = try newSubfolder("项目 2", in: root)
        let last = try newSubfolder("项目 10", in: root)
        let hidden = try newSubfolder(".隐藏", in: root)
        let long = try newSubfolder(String(repeating: "长", count: 75) + " #1", in: first)
        let image = long.appendingPathComponent("图片 #2.png")
        try sampleImage(image, red: true)
        let initial = FolderLocation(root: root)
        let listing = try readLevel(initial, previews: true)
        XCTAssertEqual(listing.items, [first, last])
        XCTAssertEqual(listing.previews?.count, 0)
        let level = try XCTUnwrap(listing.level)
        XCTAssertNil(level.child(hidden))
        XCTAssertNil(level.child(long))
        XCTAssertNil(level.child(try makePreviewFolder()))
        XCTAssertTrue(level.location.isCurrent)
        XCTAssertEqual(Set(try readLevel(initial, hidden: true).items), [first, last, hidden])
        let empty = try readLevel(XCTUnwrap(level.child(last)))
        XCTAssertTrue(empty.items.isEmpty)
        XCTAssertNotNil(empty.level)
        let second = try readLevel(XCTUnwrap(level.child(first)))
        XCTAssertEqual(second.items, [long])
        let third = try readLevel(XCTUnwrap(second.level?.child(long)), previews: true)
        XCTAssertEqual(third.items, [image])
        XCTAssertNil(third.level?.child(image))
        XCTAssertEqual(try third.previews?[image]?.read(), try Data(contentsOf: image))
        XCTAssertTrue(try XCTUnwrap(third.level).available(image))
        for (i, dir) in [first, last, hidden].enumerated() {
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(10 + i))],
                                                  ofItemAtPath: dir.path)
        }
        for sort in FolderSort.allCases {
            XCTAssertEqual(try readLevel(level.location, hidden: true, sort: sort).items,
                           try FolderListing.read(root, sortedBy: sort, showHidden: true))
        }
    }

    func testLevelRejectsSymlinksAliasesBundlesMissingAndDeniedDirectories() throws {
        let fm = FileManager.default
        let root = try makePreviewFolder(), outside = try makePreviewFolder()
        let link = root.appendingPathComponent("逃逸", isDirectory: true)
        try fm.createSymbolicLink(at: link, withDestinationURL: outside)
        let alias = root.appendingPathComponent("替身")
        let bookmark = try outside.bookmarkData(options: .suitableForBookmarkFile)
        try URL.writeBookmarkData(bookmark, to: alias)
        XCTAssertEqual(try alias.resourceValues(forKeys: [.isAliasFileKey]).isAliasFile, true)
        let package = try newSubfolder("程序.app", in: root)
        let ordinary = try newSubfolder("普通", in: root)
        let level = try XCTUnwrap(readLevel(FolderLocation(root: root)).level)
        for entry in [link, alias, package, outside] {
            XCTAssertNil(level.child(entry))
            XCTAssertFalse(level.available(entry))
        }
        XCTAssertNil(try FolderLocation(root: package).read(sortedBy: .name, showHidden: false, previewFiles: false))
        XCTAssertNil(try FolderLocation(root: alias).read(sortedBy: .name, showHidden: false, previewFiles: false))
        for text in ["file://server.invalid/path/", "https://invalid.example/", "file:///etc/../etc/"] {
            let url = try XCTUnwrap(URL(string: text))
            XCTAssertThrowsError(try readLevel(FolderLocation(root: url)))
        }
        XCTAssertThrowsError(try readLevel(FolderLocation(root: link)))
        let destination = try XCTUnwrap(level.child(ordinary))
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: ordinary.path)
        XCTAssertThrowsError(try readLevel(destination))
        XCTAssertFalse(level.available(ordinary))
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: ordinary.path)
        try fm.moveItem(at: ordinary, to: root.appendingPathComponent("已移走"))
        XCTAssertThrowsError(try readLevel(destination))
        try fm.createSymbolicLink(at: ordinary, withDestinationURL: outside)
        XCTAssertThrowsError(try readLevel(destination))
        XCTAssertFalse(level.available(ordinary))
    }

    func testLevelReplacementOfRootParentOrLeafCannotInheritRouteOrActions() throws {
        let fm = FileManager.default
        for depth in 0...2 {
            let base = try makePreviewFolder()
            let root = try newSubfolder("根", in: base)
            let parent = try newSubfolder("同名", in: root)
            let child = try newSubfolder("同名", in: parent)
            let url = child.appendingPathComponent("照片.png")
            try sampleImage(url, red: true)
            let r = try XCTUnwrap(readLevel(FolderLocation(root: root)).level)
            let p = try XCTUnwrap(readLevel(XCTUnwrap(r.child(parent))).level)
            let requested = try XCTUnwrap(p.child(child))
            let c = try XCTUnwrap(readLevel(requested).level)
            XCTAssertTrue(c.available(url))
            let victim = [root, parent, child][depth]
            let moved = base.appendingPathComponent("旧", isDirectory: true)
            try fm.moveItem(at: victim, to: moved)
            try fm.createDirectory(at: victim, withIntermediateDirectories: false)
            // Preserve the exact descendant inodes, changing just one of its ancestors.
            for item in try fm.contentsOfDirectory(at: moved, includingPropertiesForKeys: nil) {
                try fm.moveItem(at: item, to: victim.appendingPathComponent(item.lastPathComponent))
            }
            XCTAssertFalse(c.location.isCurrent)
            XCTAssertFalse(c.available(url))
            XCTAssertFalse(p.available(child))
            XCTAssertThrowsError(try readLevel(requested))
            XCTAssertFalse(try Data(contentsOf: url).isEmpty)
        }
    }
}
