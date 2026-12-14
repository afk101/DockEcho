import XCTest
@testable import DockEcho

@MainActor
final class FolderLevelFilterTests: XCTestCase {
    private let base = URL(fileURLWithPath: "/虚构的父目录", isDirectory: true)

    func testCurrentLevelNamesOnlyInOriginalOrder() {
        let names = ["送印 #2.Café.PDF", "送印 #1.pdf", "目录.txt", ".隐藏", "送印 #10.jpeg", "👩🏽‍💻 版式.pdf"]
        let items = names.map { base.appendingPathComponent($0, isDirectory: $0 == "目录.txt") }
        let full = FolderLevelFilter(items: items, scope: .fullName)
        let stem = FolderLevelFilter(items: items, scope: .stem)
        func result(_ filter: FolderLevelFilter, _ text: String) -> [URL]? {
            var rows: [URL]?
            filter.match(text) { rows = $0 }
            return rows
        }
        XCTAssertEqual(result(full, "  pdf　 送印 "), Array(items.prefix(2)))
        XCTAssertEqual(result(full, "PDF 10"), [])
        XCTAssertEqual(result(full, "虚构"), [])
        XCTAssertEqual(result(full, "👩🏽‍💻"), [items[5]])
        XCTAssertEqual(result(stem, "pdf"), [])
        XCTAssertEqual(result(stem, "Café 送印"), [items[0]])
        XCTAssertEqual(result(stem, ".TXT"), [items[2]])
        XCTAssertEqual(result(stem, "隐藏"), [items[3]])
        XCTAssertEqual(result(stem, " \t "), items)
        XCTAssertEqual(result(FolderLevelFilter(items: [], scope: .stem), "pdf"), [])
    }

    func testOnlyLastLargeMatchCanPublishEvenIfItWasAlreadyQueued() async {
        let items = (1...2_001).map { base.appendingPathComponent("校样 \($0).pdf", isDirectory: false) }
        var filter: FolderLevelFilter? = FolderLevelFilter(items: items, scope: .fullName)
        let final = expectation(description: "仅最新一次返回")
        filter?.match("校样") { _ in XCTFail("旧词覆盖新词") }
        XCTAssertTrue(filter?.pending == true)
        filter?.match("2001 pdf") {
            XCTAssertEqual($0, [items.last!])
            final.fulfill()
        }
        await fulfillment(of: [final], timeout: 2)
        XCTAssertFalse(filter?.pending == true)
        filter?.match("pdf") { _ in XCTFail("清空后仍交付") }
        filter?.match("") { XCTAssertEqual($0, items) }
        XCTAssertFalse(filter?.pending == true)
        filter?.match("校样") { _ in XCTFail("已离开该层") }
        weak var released: FolderLevelFilter?
        released = filter
        filter = nil
        XCTAssertNil(released)
        try? await Task.sleep(nanoseconds: 80_000_000)
    }
}
