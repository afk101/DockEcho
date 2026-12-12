import Foundation
import XCTest
@testable import DockEcho

extension FolderPreviewTests {
    // /var is a symlink on macOS. Exercise the real no-symlink policy, not a weaker test reader.
    func makePreviewFolder() throws -> URL {
        let package = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let folder = package.appendingPathComponent(".build/" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    func testSelectedFileIdentityAndBoundedRead() throws {
        let root = try makePreviewFolder()
        let url = root.appendingPathComponent("截图.PNG")
        let data = Data("original".utf8)
        try data.write(to: url)
        let target = try XCTUnwrap(FolderLocalFile(listed: url))
        XCTAssertTrue(target.isCurrent)
        XCTAssertEqual(try target.read(), data)
        XCTAssertEqual(try target.read(), data, "reading must not change the original")
        let moved = root.appendingPathComponent("移动.png")
        try FileManager.default.moveItem(at: url, to: moved)
        XCTAssertThrowsError(try target.read())
        try data.write(to: url)
        XCTAssertThrowsError(try target.read(), "same name, size and content but different file")
        let replacement = try XCTUnwrap(FolderLocalFile(listed: url))
        try Data("modified".utf8).write(to: url)
        XCTAssertFalse(replacement.isCurrent)
        XCTAssertThrowsError(try replacement.read())
        XCTAssertEqual(try Data(contentsOf: moved), data)
    }

    func testFilePreviewRefusesLinksDirectoriesEmptyOversizeAndOtherTypes() throws {
        let root = try makePreviewFolder()
        let folder = root.appendingPathComponent("实际目录.pdf")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let txt = folder.appendingPathComponent("text.txt")
        try Data([1]).write(to: txt)
        let link = root.appendingPathComponent("shortcut.jpg")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: txt)
        let large = root.appendingPathComponent("large.png")
        try Data().write(to: large)
        for file in [folder, txt, link, large] { XCTAssertNil(FolderLocalFile(listed: file)) }
        let handle = try FileHandle(forWritingTo: large)
        try handle.truncate(atOffset: UInt64(FolderFileLimits.maximumBytes + 1))
        try handle.close()
        XCTAssertNil(FolderLocalFile(listed: large))
        let alias = root.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: folder)
        try Data([1]).write(to: folder.appendingPathComponent("photo.png"))
        let indirect = try XCTUnwrap(FolderLocalFile(listed: alias.appendingPathComponent("photo.png")))
        XCTAssertThrowsError(try indirect.read())
    }

    func testNoHydrationEvenOnThrowAndRemoteOrUnavailableMetadataIsRejected() throws {
        let policy = IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES
        let previous = getiopolicy_np(policy, IOPOL_SCOPE_THREAD)
        XCTAssertThrowsError(try FolderLocalIO.withoutDownloads {
            XCTAssertEqual(getiopolicy_np(policy, IOPOL_SCOPE_THREAD), IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
            throw CocoaError(.fileReadNoPermission)
        })
        XCTAssertEqual(getiopolicy_np(policy, IOPOL_SCOPE_THREAD), previous)
        for input in ["file://server/share/a.png", "https://invalid.example/a.png", "file:///f/../a.png"] {
            XCTAssertFalse(FolderLocalIO.isLocal(try XCTUnwrap(URL(string: input))))
        }
        XCTAssertFalse(FolderLocalFile.isResident(local: false, ubiquitous: false, status: nil))
        XCTAssertFalse(FolderLocalFile.isResident(local: nil, ubiquitous: false, status: nil))
        XCTAssertFalse(FolderLocalFile.isResident(local: true, ubiquitous: true, status: .notDownloaded))
        XCTAssertFalse(FolderLocalFile.isResident(local: true, ubiquitous: true, status: nil))
        XCTAssertTrue(FolderLocalFile.isResident(local: true, ubiquitous: false, status: nil))
        XCTAssertTrue(FolderLocalFile.isResident(local: true, ubiquitous: true, status: .current))
    }
}

extension FolderPreviewTests {
    func testOptInSnapshotIsNotReusedAcrossSettingsAndDoesNotAdoptReplacement() throws {
        let folder = try makePreviewFolder()
        let image = folder.appendingPathComponent("a.png")
        let text = folder.appendingPathComponent("note.txt")
        try Data([1]).write(to: image)
        try Data([2]).write(to: text)
        let loader = FolderListingLoader()
        func load(_ url: URL, enabled: Bool) throws -> FolderListing? {
            let done = expectation(description: "listing received")
            var result: Result<FolderListing?, Error>?
            _ = loader.load(url, sortedBy: .name, showHidden: false, previewFiles: enabled) {
                result = $0
                done.fulfill()
            }
            wait(for: [done], timeout: 2)
            return try XCTUnwrap(result).get()
        }
        let first = try XCTUnwrap(load(folder, enabled: false))
        XCTAssertNil(first.previews)
        let second = try XCTUnwrap(load(folder, enabled: true))
        XCTAssertEqual(first.items, second.items)
        XCTAssertEqual(second.previews?.count, 1)
        let old = try XCTUnwrap(second.previews?[image])
        try Data([3]).write(to: image, options: .atomic)
        XCTAssertThrowsError(try old.read())
        XCTAssertNil(try XCTUnwrap(load(folder, enabled: false)).previews)
        XCTAssertNil(try load(image, enabled: true))
        XCTAssertNil(try load(try XCTUnwrap(URL(string: "file://invalid.example/share/")), enabled: true))
    }
}
