import XCTest
@testable import DockEcho

final class TrayCopyFixture {
    private let fm = FileManager.default
    let root: URL
    let suite: String
    let defaults: UserDefaults

    init() throws {
        suite = "DockEcho.Copy." + UUID().uuidString
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        // XCTest can select /var/folders despite TMPDIR. Keep all samples inside this checkout.
        root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(".build").appendingPathComponent(suite, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
    }

    deinit {
        defaults.removePersistentDomain(forName: suite)
        try? fm.removeItem(at: root)
    }

    func folder(_ name: String) throws -> URL {
        let url = root.appendingPathComponent(name, isDirectory: true)
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func file(_ name: String = "设备说明.pdf", in group: String = "设计", bytes: Data = Data([255, 0, 65])) throws -> URL {
        let url = try folder(group).appendingPathComponent(name)
        try bytes.write(to: url, options: .withoutOverwriting)
        return url
    }

    func job(_ source: URL, _ directory: URL) throws -> TrayCopyJob {
        try TrayCopyJob(source: XCTUnwrap(FileTrayItem(source)), folder: TrayCopyFolder(directory))
    }
}

final class TrayCopyFileTests: XCTestCase {
    private let fm = FileManager.default

    func testExclusiveCopyNeverReplacesOrSharesLaterChanges() throws {
        let f = try TrayCopyFixture()
        let source = try f.file()
        let bytes = try Data(contentsOf: source)
        let dir = try f.folder("交付")
        let job = try f.job(source, dir)
        XCTAssertNil(job.preflight())
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: dir.path), [])
        XCTAssertEqual(job.copy(), .copied)
        let output = dir.appendingPathComponent(source.lastPathComponent)
        XCTAssertEqual(try Data(contentsOf: output), bytes)
        try Data("独立修改".utf8).write(to: output)
        XCTAssertEqual(job.copy(), .skipped)
        XCTAssertEqual(try Data(contentsOf: output), Data("独立修改".utf8))
        XCTAssertEqual(try Data(contentsOf: source), bytes)
        XCTAssertEqual(try f.job(source, source.deletingLastPathComponent()).copy(), .skipped)
        XCTAssertEqual(try Data(contentsOf: source), bytes)
    }

    func testSameNamesAndAnEmptySourceFollowSelectionOrder() throws {
        let f = try TrayCopyFixture()
        let first = try f.file(bytes: Data())
        let second = try f.file(in: "产品")
        let dir = try f.folder("提交")
        XCTAssertEqual(try f.job(first, dir).copy(), .copied)
        XCTAssertEqual(try f.job(second, dir).copy(), .skipped)
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent(first.lastPathComponent)), Data())
        XCTAssertEqual(try Data(contentsOf: second), Data([255, 0, 65]))
    }

    func testPreflightDoesNotLicenseMovedOrReplacedItems() throws {
        let f = try TrayCopyFixture()
        let dir = try f.folder("投递")
        let src = try f.file()
        let job = try f.job(src, dir)
        XCTAssertNil(job.preflight())
        let parked = f.root.appendingPathComponent("原件")
        try fm.moveItem(at: src, to: parked)
        XCTAssertEqual(job.copy(), .failed(.source))
        try Data("其他".utf8).write(to: src)
        XCTAssertEqual(job.copy(), .failed(.source))
        let second = try f.job(src, dir)
        XCTAssertNil(second.preflight())
        let old = f.root.appendingPathComponent("旧目录")
        try fm.moveItem(at: dir, to: old)
        XCTAssertEqual(second.copy(), .failed(.folder))
        try fm.createDirectory(at: dir, withIntermediateDirectories: false)
        XCTAssertEqual(second.copy(), .failed(.folder))
        for folder in [dir, old] { XCTAssertEqual(try fm.contentsOfDirectory(atPath: folder.path), []) }
        XCTAssertEqual(try Data(contentsOf: parked), Data([255, 0, 65]))
    }

    func testNoDirectoryCloudURLAliasOrLinkedPath() throws {
        let f = try TrayCopyFixture()
        let dir = try f.folder("目标")
        let src = try f.file()
        XCTAssertThrowsError(try TrayCopyFolder(src))
        XCTAssertThrowsError(try TrayCopyFolder(try XCTUnwrap(URL(string: "file://elsewhere.invalid/path"))))
        XCTAssertThrowsError(try TrayCopyFolder(try XCTUnwrap(URL(string: "https://example.invalid/docs"))))
        XCTAssertThrowsError(try TrayCopyFolder(try f.folder("应用.app")))
        XCTAssertEqual(try f.job(dir, dir).copy(), .failed(.regular))
        let link = f.root.appendingPathComponent("转向", isDirectory: true)
        try fm.createSymbolicLink(at: link, withDestinationURL: f.root)
        XCTAssertThrowsError(try TrayCopyFolder(link))
        XCTAssertThrowsError(try TrayCopyFolder(link.appendingPathComponent("目标", isDirectory: true)))
        let linked = link.appendingPathComponent("设计").appendingPathComponent(src.lastPathComponent)
        XCTAssertEqual(try f.job(linked, dir).copy(), .failed(.link))
        try fm.linkItem(at: src, to: f.root.appendingPathComponent("另一个名字"))
        XCTAssertEqual(try f.job(src, dir).copy(), .failed(.regular))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: dir.path), [])
    }

    func testConcurrentNameAndDanglingLinkStayUntouched() throws {
        let f = try TrayCopyFixture()
        let src = try f.file()
        let dir = try f.folder("并发")
        let output = dir.appendingPathComponent(src.lastPathComponent)
        let job = try f.job(src, dir)
        let incoming = Data("抢先写入".utf8)
        XCTAssertEqual(job.copy(publish: { fd, to, name in
            try incoming.write(to: output, options: .withoutOverwriting)
            return try TrayCopyJob.publish(fd, to, name)
        }), .skipped)
        XCTAssertEqual(try Data(contentsOf: output), incoming)
        let dangling = try f.folder("有链接")
        let entry = dangling.appendingPathComponent(src.lastPathComponent)
        let missing = f.root.appendingPathComponent("绝不能创建")
        try fm.createSymbolicLink(at: entry, withDestinationURL: missing)
        XCTAssertEqual(try f.job(src, dangling).copy(), .skipped)
        XCTAssertFalse(fm.fileExists(atPath: missing.path))
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: entry.path), missing.path)
    }

    func testUnwritableAndSpaceOrIOFailureDoNotRetryOrDelete() throws {
        let f = try TrayCopyFixture()
        let src = try f.file()
        let dir = try f.folder("不可写")
        let job = try f.job(src, dir)
        try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: dir.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path) }
        XCTAssertEqual(job.copy(), .failed(.permission))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: dir.path), [])
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        var calls = 0
        let entry = dir.appendingPathComponent(src.lastPathComponent)
        for (code, issue) in [(ENOSPC, TrayCopyIssue.full), (EIO, .failure)] {
            let result = job.copy(publish: { _, _, _ in
                calls += 1
                if code == EIO { try Data([7]).write(to: entry, options: .withoutOverwriting) }
                throw TrayCopyIssue.system(code)
            })
            XCTAssertEqual(result, .failed(issue))
        }
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(try Data(contentsOf: entry), Data([7]))
        XCTAssertEqual(try Data(contentsOf: src), Data([255, 0, 65]))
    }

    func testInterruptedWriteDoesNotRemoveAnyEntry() throws {
        let f = try TrayCopyFixture()
        let src = try f.file()
        let dir = try f.folder("未完成")
        let job = try f.job(src, dir)
        // A read from an invalid descriptor fails after exclusively creating the output.
        XCTAssertEqual(job.copy(publish: { _, to, name in
            try TrayCopyJob.publish(-1, to, name)
        }), .failed(.partial))
        let entry = dir.appendingPathComponent(src.lastPathComponent)
        XCTAssertEqual(try Data(contentsOf: entry), Data())
        XCTAssertEqual(job.copy(), .skipped)
        XCTAssertEqual(try Data(contentsOf: src), Data([255, 0, 65]))
    }

    func testLastCancellationCheckIsAfterOpeningBothHandles() throws {
        let f = try TrayCopyFixture()
        let dir = try f.folder("投递")
        let job = try f.job(f.file(), dir)
        var checks = 0
        XCTAssertEqual(job.copy(allowed: { checks += 1; return checks == 1 }), .cancelled)
        XCTAssertEqual(checks, 2)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: dir.path), [])
    }
}
