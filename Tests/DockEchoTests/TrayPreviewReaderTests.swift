import XCTest
@testable import DockEcho

extension FolderPreviewTests {
    func testTrayPreviewRejectsChangedEntriesLinksAndNonImages() async throws {
        let root = try makePreviewFolder()
        let fm = FileManager.default
        let url = root.appendingPathComponent("样图.PNG")
        try sampleImage(url, red: true)
        let original = try XCTUnwrap(FileTrayItem(url))
        let reader = TrayPreviewReader()
        let source = await reader.file(for: original)
        let file = try XCTUnwrap(source)
        let rendered = await reader.page(of: file, number: 1)
        XCTAssertNotNil(rendered)
        let old = root.appendingPathComponent("旧版.png")
        try fm.moveItem(at: url, to: old)
        try sampleImage(url, red: false)
        let stale = await reader.file(for: original)
        XCTAssertNil(stale)
        let stalePage = await reader.page(of: file, number: 1)
        XCTAssertNil(stalePage)

        let text = root.appendingPathComponent("定稿.txt")
        try Data(contentsOf: old).write(to: text)
        let folder = root.appendingPathComponent("目录.pdf", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        let link = root.appendingPathComponent("链接.png")
        try fm.createSymbolicLink(at: link, withDestinationURL: url)
        XCTAssertNil(FileTrayItem(link))
        let indirect = root.appendingPathComponent("快捷目录", isDirectory: true)
        try fm.createSymbolicLink(at: indirect, withDestinationURL: root)
        let hard = root.appendingPathComponent("硬链接.png")
        try fm.linkItem(at: old, to: hard)
        let alias = root.appendingPathComponent("替身.png")
        let bookmark = try url.bookmarkData(options: .suitableForBookmarkFile, includingResourceValuesForKeys: nil, relativeTo: nil)
        try URL.writeBookmarkData(bookmark, to: alias)
        XCTAssertEqual(try alias.resourceValues(forKeys: [.isAliasFileKey]).isAliasFile, true)
        for refused in [text, folder, indirect.appendingPathComponent(url.lastPathComponent), old, hard, alias] {
            let item = try XCTUnwrap(FileTrayItem(refused))
            let source = await reader.file(for: item)
            XCTAssertNil(source, refused.lastPathComponent)
        }
        var info = stat()
        XCTAssertEqual(lstat(url.path, &info), 0)
        info.st_flags |= UInt32(SF_DATALESS)
        XCTAssertNil(FolderLocalFile(listed: url, attributes: info))
    }

    func testTrayPreviewCannotReadPrivateFile() async throws {
        let root = try makePreviewFolder()
        let url = root.appendingPathComponent("保密.png")
        try sampleImage(url, red: false)
        let item = try XCTUnwrap(FileTrayItem(url))
        let reader = TrayPreviewReader()
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: url.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path) }
        XCTAssertThrowsError(try Data(contentsOf: url))
        if let source = await reader.file(for: item) {
            let page = await reader.page(of: source, number: 1)
            XCTAssertNil(page)
        }
    }

    func testTrayPreviewRejectsReplacementAtDecoderHandoff() async throws {
        let root = try makePreviewFolder()
        let url = root.appendingPathComponent("报价单.pdf")
        try samplePDF(url)
        let reader = TrayPreviewReader { file, page in
            XCTAssertFalse(Thread.isMainThread)
            let frame = FolderFilePage.render(file, page: page)
            XCTAssertNotNil(frame)
            do { try Data("已替换".utf8).write(to: url, options: .atomic) }
            catch { XCTFail("无法替换测试样本：\(error)") }
            return frame
        }
        let item = try XCTUnwrap(FileTrayItem(url))
        let source = await reader.file(for: item)
        let result = await reader.page(of: try XCTUnwrap(source), number: 2)
        XCTAssertNil(result)
    }
}
