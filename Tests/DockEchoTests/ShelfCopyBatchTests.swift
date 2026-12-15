import XCTest
@testable import DockEcho

@MainActor
final class ShelfCopyBatchTests: XCTestCase {
    private let fm = FileManager.default

    private func selection(_ f: TrayCopyFixture) throws -> ShelfFolder {
        let target = try ShelfFolder(f.folder("交付"))
        let catalog = ShelfFolders(enabled: true, folders: [target], copyOnDrop: true)
        XCTAssertTrue(catalog.save(replacing: ShelfFolders(), in: f.defaults))
        return target
    }

    private func drop(_ urls: [URL], to folder: ShelfFolder, in f: TrayCopyFixture) -> ShelfCopyDrop? {
        ShelfCopyDrop(urls: urls, target: folder, displayKey: "sample", defaults: f.defaults)
    }

    func testAcceptsOnlyTheCompleteOrdinaryLocalSelectionAndSavedDestination() throws {
        let f = try TrayCopyFixture()
        let target = try selection(f), a = try f.file()
        let link = f.root.appendingPathComponent("链接")
        try fm.createSymbolicLink(at: link, withDestinationURL: a.deletingLastPathComponent())
        let hard = try f.file("硬链接")
        try fm.linkItem(at: hard, to: f.root.appendingPathComponent("副名"))
        let invalid = try [link, link.appendingPathComponent(a.lastPathComponent), hard, f.folder("包.app"),
                           f.folder("目录"), f.root.appendingPathComponent("失效"),
                           XCTUnwrap(URL(string: "file://unavailable.invalid/a")), XCTUnwrap(URL(string: "https://example.invalid"))]
        for url in invalid { XCTAssertNil(drop([a, url], to: target, in: f), url.path) }
        XCTAssertNil(drop([], to: target, in: f))
        XCTAssertNil(drop([a, a], to: target, in: f))
        XCTAssertNil(drop([a], to: try ShelfFolder(f.folder("其他/交付")), in: f))
        XCTAssertNotNil(drop([a], to: target, in: f))
        try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: target.url.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: target.url.path) }
        XCTAssertNil(drop([a], to: target, in: f))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: target.url.path), [])
    }

    func testFreshTrayIdentityCannotStandInForTheOriginalShelfSelection() throws {
        let f = try TrayCopyFixture()
        let target = try selection(f), source = try f.file()
        try fm.moveItem(at: target.url, to: f.root.appendingPathComponent("旧目录"))
        try fm.createDirectory(at: target.url, withIntermediateDirectories: false)
        // Ordinary tray preflight knows only the newly supplied destination. A shelf drop
        // must additionally match the identity saved when the user added that folder.
        var job = try f.job(source, target.url)
        XCTAssertNil(job.preflight())
        job.shelf = target
        XCTAssertEqual(job.preflight(), .folder)
        XCTAssertEqual(job.copy(), .failed(.folder))
        XCTAssertNil(drop([source], to: target, in: f))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: target.url.path), [])
    }

    func testAfterDropNeverRebindToAnotherDestinationAndCheckPermissionAgain() throws {
        for replace in [true, false] {
            let f = try TrayCopyFixture()
            let target = try selection(f)
            let plan = try XCTUnwrap(drop([f.file()], to: target, in: f))
            let batch = TrayCopyBatch(defaults: f.defaults, drop: plan) { _, _, _ in
                XCTFail("must fail before opening an output")
                return .copied
            }
            let moved = f.root.appendingPathComponent("原目录")
            if replace {
                try fm.moveItem(at: target.url, to: moved)
                try fm.createDirectory(at: target.url, withIntermediateDirectories: false)
            } else {
                try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: target.url.path)
            }
            defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: target.url.path) }
            let done = expectation(description: "visible failure")
            batch.didFinish = { done.fulfill() }
            XCTAssertTrue(batch.submit(sources: plan.sources, folders: [plan.folder]))
            wait(for: [done], timeout: 3)
            XCTAssertEqual(batch.results, [.failed(replace ? .folder : .permission)])
            XCTAssertEqual(try fm.contentsOfDirectory(atPath: target.url.path), [])
            if replace { XCTAssertEqual(try fm.contentsOfDirectory(atPath: moved.path), []) }
        }
    }

    func testBoundBatchKeepsOneSuccessReportsReplacedSourceAndCancelsRest() throws {
        let f = try TrayCopyFixture()
        let target = try selection(f), moved = try f.file()
        let sources = try [moved, f.file("新增"), f.file("剩余")]
        let plan = try XCTUnwrap(drop(sources, to: target, in: f))
        let batch = TrayCopyBatch(defaults: f.defaults, drop: plan)
        try fm.moveItem(at: moved, to: f.root.appendingPathComponent("原文件"))
        try Data([5]).write(to: moved)
        XCTAssertFalse(batch.submit(sources: plan.sources.reversed(), folders: [plan.folder]))
        XCTAssertFalse(batch.submit(sources: plan.sources, folders: [try TrayCopyFolder(f.folder("别处"))]))
        let done = expectation(description: "partial success")
        batch.didFinish = { done.fulfill() }
        batch.didChange = { [weak batch] in
            if batch?.results.count == 2 && batch?.stopping == false { batch?.cancel() }
        }
        XCTAssertTrue(batch.submit(sources: plan.sources, folders: [plan.folder]))
        XCTAssertFalse(batch.submit(sources: plan.sources, folders: [plan.folder]))
        wait(for: [done], timeout: 3)
        XCTAssertEqual(batch.results, [.failed(.source), .copied, .cancelled])
        XCTAssertFalse(batch.submit(sources: plan.sources, folders: [plan.folder]))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: target.url.path), ["新增"])
        XCTAssertEqual(try Data(contentsOf: moved), Data([5]))
    }

    func testEvenRestoredSettingsCannotReviveAnOldRequest() throws {
        for key in [PreviewPrivacyKeys.presentation, PreviewPrivacyKeys.paused, PinSetDefaults.key,
                    DisplayPreferenceConstants.keyPrefix + "sample", ShelfFolderDefaults.key] {
            let f = try TrayCopyFixture()
            let target = try selection(f)
            let plan = try XCTUnwrap(drop([f.file()], to: target, in: f))
            let batch = TrayCopyBatch(defaults: f.defaults, drop: plan)
            let saved = f.defaults.object(forKey: key)
            if key == PreviewPrivacyKeys.presentation || key == PreviewPrivacyKeys.paused {
                f.defaults.set(true, forKey: key)
            } else { f.defaults.set(Data(), forKey: key) }
            f.defaults.set(saved, forKey: key)
            XCTAssertFalse(batch.submit(sources: plan.sources, folders: [plan.folder]))
            XCTAssertEqual(try fm.contentsOfDirectory(atPath: target.url.path), [])
        }
    }
}
