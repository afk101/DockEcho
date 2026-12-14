import XCTest
@testable import DockEcho

final class ShelfFolderIdentityTests: XCTestCase {
    func testCatalogStartsDisabledAndSurvivesReopeningWithoutEnteringTransfer() throws {
        let f = try TrayCopyFixture()
        let previous = try XCTUnwrap(ShelfFolders.load(f.defaults))
        XCTAssertFalse(previous.enabled || previous.customOnly)
        XCTAssertTrue(previous.folders.isEmpty)
        XCTAssertNil(f.defaults.object(forKey: ShelfFolderDefaults.key))
        let portable = PortableSetting.snapshot(f.defaults)
        let a = try ShelfFolder(f.folder("设计/发布")), b = try ShelfFolder(f.folder("开发/发布"))
        let saved = ShelfFolders(enabled: true, folders: [b, a])
        XCTAssertTrue(saved.save(replacing: previous, in: f.defaults))
        XCTAssertEqual(saved.titles[a.url], "发布 — 设计")
        XCTAssertEqual(saved.titles[b.url], "发布 — 开发")
        XCTAssertTrue(f.defaults.synchronize())
        let reopened = try XCTUnwrap(UserDefaults(suiteName: f.suite))
        XCTAssertEqual(ShelfFolders.load(reopened), saved)
        XCTAssertEqual(PortableSetting.snapshot(reopened), portable)
        XCTAssertFalse(previous.save(replacing: previous, in: f.defaults))
        XCTAssertFalse(ShelfFolders(folders: [a, a]).save(replacing: saved, in: f.defaults))
        f.defaults.set(true, forKey: PreviewPrivacyKeys.presentation)
        XCTAssertNil(ShelfFolders.load(f.defaults))
        XCTAssertFalse(previous.save(replacing: saved, in: f.defaults))
        f.defaults.set(false, forKey: PreviewPrivacyKeys.presentation)
        XCTAssertEqual(ShelfFolders.load(f.defaults), saved)
        let damaged = Data([0, 42])
        f.defaults.set(damaged, forKey: ShelfFolderDefaults.key)
        XCTAssertNil(ShelfFolders.load(f.defaults))
        XCTAssertFalse(saved.save(replacing: previous, in: f.defaults))
        XCTAssertEqual(f.defaults.data(forKey: ShelfFolderDefaults.key), damaged)
    }

    func testFirstListingAndNestedActionsStayBoundAcrossRestartAndSamePathReplacement() throws {
        let f = try TrayCopyFixture()
        let root = try f.folder("工作")
        let saved = try ShelfFolder(root)
        let restored = try PropertyListDecoder().decode(ShelfFolder.self, from: PropertyListEncoder().encode(saved))
        let file = try f.file(in: "工作/交付")
        let sub = file.deletingLastPathComponent()
        XCTAssertTrue(restored.isCurrent)
        func level(_ at: FolderLocation) throws -> FolderLevel {
            let listing = try at.read(sortedBy: .name, showHidden: true, previewFiles: false)
            return try XCTUnwrap(listing?.level)
        }
        let first = FolderLocation(root: root, shelf: restored)
        let original = try level(first)
        let nested = try level(XCTUnwrap(original.child(sub)))
        XCTAssertTrue(nested.available(file))
        XCTAssertFalse(first.accepts(try level(FolderLocation(root: root)).location))
        let moved = f.root.appendingPathComponent("移走", isDirectory: true)
        try FileManager.default.moveItem(at: root, to: moved)
        XCTAssertFalse(restored.isCurrent)
        _ = try f.folder("工作")
        try FileManager.default.moveItem(at: moved.appendingPathComponent("交付"), to: sub)
        XCTAssertNotEqual(try ShelfFolder(root), saved)
        XCTAssertFalse(restored.isCurrent)
        XCTAssertFalse(nested.available(file))
        XCTAssertFalse(first.accepts(original.location))
        XCTAssertThrowsError(try first.read(sortedBy: .name, showHidden: false, previewFiles: false))
        XCTAssertNotNil(try FolderLocation(root: root).read(sortedBy: .name, showHidden: false, previewFiles: false))
    }

    func testRejectLinksAtAnyDepthAliasesFilesPackagesMissingAndRemoteReferences() throws {
        let f = try TrayCopyFixture()
        let actual = try f.folder("本机")
        _ = try f.folder("本机/子目录")
        let link = f.root.appendingPathComponent("链接", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: actual)
        let alias = f.root.appendingPathComponent("替身")
        try URL.writeBookmarkData(actual.bookmarkData(options: .suitableForBookmarkFile), to: alias)
        let examples = try [link, link.appendingPathComponent("子目录"), alias, f.file(), f.folder("应用.app"),
                            f.root.appendingPathComponent("不存在"), XCTUnwrap(URL(string: "file://server.invalid/data/")),
                            XCTUnwrap(URL(string: "https://invalid.example/data/"))]
        for url in examples { XCTAssertThrowsError(try ShelfFolder(url), url.absoluteString) }
        let saved = try ShelfFolder(actual)
        let parked = f.root.appendingPathComponent("待用", isDirectory: true)
        try FileManager.default.moveItem(at: actual, to: parked)
        try FileManager.default.createSymbolicLink(at: actual, withDestinationURL: parked)
        XCTAssertFalse(saved.isCurrent)
        XCTAssertThrowsError(try FolderLocation(root: actual, shelf: saved)
            .read(sortedBy: .name, showHidden: false, previewFiles: false))
    }
}
