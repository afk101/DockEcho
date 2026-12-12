import XCTest
@testable import DockEcho

extension TrayCopyFixture {
    @discardableResult
    func configure(_ urls: [URL]) throws -> [TrayCopyFolder] {
        let folders = try urls.map(TrayCopyFolder.init)
        defaults.set(try PropertyListEncoder().encode(folders), forKey: TrayCopyDefaults.foldersKey)
        defaults.set(true, forKey: FileTrayConstants.enabledKey)
        defaults.set(true, forKey: TrayCopyDefaults.enabledKey)
        return folders
    }
}

@MainActor final class TrayCopyBatchTests: XCTestCase {
    func testSingleSubmissionAndCancelAfterSuccess() throws {
        let f = try TrayCopyFixture()
        let source = try f.file()
        let items = [try XCTUnwrap(FileTrayItem(source))]
        let folders = try f.configure([f.folder("一"), f.folder("二"), f.folder("三")])
        let done = expectation(description: "completed")
        let batch = TrayCopyBatch(defaults: f.defaults) { fd, to, name in
            XCTAssertFalse(Thread.isMainThread)
            return try TrayCopyJob.publish(fd, to, name)
        }
        batch.didChange = { [weak batch] in
            XCTAssertTrue(Thread.isMainThread)
            if batch?.results.count == 1 && batch?.stopping == false { batch?.cancel() }
        }
        batch.didFinish = { done.fulfill() }
        XCTAssertFalse(batch.submit(sources: items, folders: []))
        XCTAssertFalse(batch.submit(sources: [], folders: folders))
        XCTAssertFalse(batch.submit(sources: items, folders: [try TrayCopyFolder(f.folder("未保存"))]))
        XCTAssertTrue(batch.submit(sources: items, folders: folders))
        XCTAssertFalse(batch.submit(sources: items, folders: folders))
        wait(for: [done], timeout: 3)
        XCTAssertEqual(batch.results, [.copied, .cancelled, .cancelled])
        XCTAssertFalse(batch.submit(sources: items, folders: folders))
        XCTAssertEqual(try Data(contentsOf: folders[0].url.appendingPathComponent(source.lastPathComponent)),
                       try Data(contentsOf: source))
        for dir in folders.dropFirst() { XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.url.path), []) }
    }

    func testReplacementBetweenJobsAndUnrelatedSourceCanStillSucceed() throws {
        let f = try TrayCopyFixture()
        let sources = try [f.file(), f.file("正文.txt")].map { try XCTUnwrap(FileTrayItem($0)) }
        let left = try f.folder("一"), right = try f.folder("二")
        let folders = try f.configure([left, right])
        let batch = TrayCopyBatch(defaults: f.defaults)
        let done = expectation(description: "finished after replacement")
        batch.didChange = { [weak batch] in
            guard batch?.results.count == 1 else { return }
            do {
                try FileManager.default.moveItem(at: right, to: f.root.appendingPathComponent("移走"))
                try FileManager.default.createDirectory(at: right, withIntermediateDirectories: false)
            } catch { XCTFail("\(error)") }
        }
        batch.didFinish = { done.fulfill() }
        XCTAssertTrue(batch.submit(sources: sources, folders: folders))
        wait(for: [done], timeout: 3)
        XCTAssertEqual(batch.results, [.copied, .failed(.folder), .copied, .failed(.folder)])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: right.path), [])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: left.path).count, 2)
    }

    func testProtectionAndBothSwitchesRetireQueuedWorkEvenAfterImmediateReenable() throws {
        for key in [PreviewPrivacyKeys.presentation, FileTrayConstants.enabledKey, TrayCopyDefaults.enabledKey] {
            let f = try TrayCopyFixture()
            let items = [try XCTUnwrap(FileTrayItem(f.file()))]
            let folders = try f.configure([f.folder("一"), f.folder("二")])
            let started = expectation(description: "system operation started")
            let done = expectation(description: "operation returned")
            let gate = DispatchSemaphore(value: 0)
            let batch = TrayCopyBatch(defaults: f.defaults) { fd, to, name in
                started.fulfill()
                XCTAssertEqual(gate.wait(timeout: .now() + 3), .success)
                return try TrayCopyJob.publish(fd, to, name)
            }
            batch.didChange = { XCTFail("do not redisplay any retired result") }
            batch.didFinish = { done.fulfill() }
            XCTAssertTrue(batch.submit(sources: items, folders: folders))
            wait(for: [started], timeout: 3)
            f.defaults.set(key == PreviewPrivacyKeys.presentation, forKey: key)
            XCTAssertTrue(batch.stopping)
            f.defaults.set(key != PreviewPrivacyKeys.presentation, forKey: key)
            gate.signal()
            wait(for: [done], timeout: 3)
            XCTAssertTrue(batch.results.isEmpty && batch.jobs.isEmpty)
            XCTAssertFalse(batch.submit(sources: items, folders: folders))
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folders[0].url.path).count, 1)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folders[1].url.path), [])
        }
    }

    func testPreflightFailureDoesNotStopOrAdoptAnInvalidSource() throws {
        let f = try TrayCopyFixture()
        let item = try f.file()
        let replaced = try XCTUnwrap(FileTrayItem(item))
        let normal = try XCTUnwrap(FileTrayItem(f.file("阅读.txt")))
        let dir = try XCTUnwrap(FileTrayItem(f.folder("目录")))
        let folders = try f.configure([f.folder("交付")])
        let batch = TrayCopyBatch(defaults: f.defaults)
        let done = expectation(description: "mixed batch")
        batch.didFinish = { done.fulfill() }
        try FileManager.default.moveItem(at: item, to: f.root.appendingPathComponent("原件"))
        try Data().write(to: item)
        XCTAssertTrue(batch.submit(sources: [replaced, dir, normal], folders: folders))
        wait(for: [done], timeout: 3)
        XCTAssertEqual(batch.results, [.failed(.source), .failed(.regular), .copied])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folders[0].url.path), ["阅读.txt"])
    }
}
