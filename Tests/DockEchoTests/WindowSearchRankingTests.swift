import AppKit
import Carbon.HIToolbox
import XCTest
@testable import DockEcho

@MainActor
final class WindowSearchRankingTests: XCTestCase {
    private func result(_ id: pid_t, _ title: String, app: String = "商店") -> WindowSearchResult {
        let owner = WindowSearchApp(pid: id, bundleID: "org.example.\(id)", name: app)
        let window = WindowInfo(element: AXUIElementCreateApplication(id), windowID: 0, pid: id,
                                title: title, isMinimized: false)
        return WindowSearchResult(app: owner, window: window, source: "a", screenLabel: "本屏")
    }

    private func open() -> WindowSearchPanel {
        _ = NSApplication.shared
        let panel = WindowSearchPanel(frame: NSRect(x: 0, y: 0, width: 572, height: 434),
                                      frontOnly: false, destination: "a", locationMode: .off)
        XCTAssertTrue(panel.makeFirstResponder(panel.query))
        return panel
    }

    private func titles(_ panel: WindowSearchPanel) -> [String] {
        (0..<panel.table.numberOfRows).compactMap {
            (panel.tableView(panel.table, viewFor: nil, row: $0) as? NSTableCellView)?.textField?.stringValue
        }
    }

    func testOrderChangesOnlyUntilManualSelectionThenNewQuerySortsAllAgain() throws {
        let panel = open()
        defer { panel.clear() }
        var chosen = [pid_t]()
        panel.onChoose = { chosen.append($0.window.pid) }
        panel.append([result(1, "历史订单页"), result(2, "订单列表"), result(3, "订单")], finished: false)
        try panel.typeSearch("订单")
        XCTAssertEqual(titles(panel), ["订单", "订单列表", "历史订单页"])
        XCTAssertEqual(panel.table.selectedRow, 0)
        try panel.pressSearchKey(kVK_DownArrow)
        let revision = panel.revision
        panel.append([result(4, "订单"), result(5, "订单列表")], finished: false)
        XCTAssertEqual(titles(panel), ["订单", "订单列表", "历史订单页", "订单", "订单列表"])
        XCTAssertEqual(panel.revision, revision)
        try panel.pressSearchKey(kVK_Return)
        XCTAssertEqual(chosen, [2])

        try panel.typeSearch("订单列")
        panel.append([result(6, "订单列")], finished: true)
        XCTAssertEqual(titles(panel), ["订单列", "订单列表", "订单列表"])
        try panel.pressSearchKey(kVK_Return)
        XCTAssertEqual(chosen, [2, 2])
        try panel.typeSearch("")
        XCTAssertEqual(titles(panel), panel.all.map(\.window.title))
    }

    func testAutoSelectionTracksBestHitAndDeselectingUnlocksLateBatches() throws {
        let panel = open()
        defer { panel.clear() }
        var chosen = [pid_t]()
        panel.onChoose = { chosen.append($0.window.pid) }
        try panel.typeSearch("订单")
        panel.append([result(1, "历史订单页")], finished: false)
        panel.append([result(2, "订单列表")], finished: false)
        panel.append([result(3, "订单")], finished: false)
        XCTAssertEqual(titles(panel), ["订单", "订单列表", "历史订单页"])
        XCTAssertEqual(panel.table.selectedRow, 0)
        panel.table.selectRowIndexes(IndexSet(integer: 2), byExtendingSelection: false)
        panel.append([result(4, "订单明细"), result(5, "订单")], finished: false)
        XCTAssertEqual(titles(panel), ["订单", "订单列表", "历史订单页", "订单明细", "订单"])
        panel.table.deselectAll(nil)
        XCTAssertEqual(titles(panel), ["订单", "订单", "订单列表", "订单明细", "历史订单页"])
        try panel.pressSearchKey(kVK_Return)
        XCTAssertTrue(chosen.isEmpty)
        panel.append([result(6, "订单")], finished: true)
        try panel.pressSearchKey(kVK_Return)
        XCTAssertEqual(chosen, [3])
    }

    func testCrossFieldTermsUseBestFieldThenWeakestTermWithWholePhrasePriority() throws {
        let panel = open()
        defer { panel.clear() }
        let rows = [result(1, "历史订单", app: "商店"),
                    result(2, "订单列表", app: "商店"),
                    result(3, "订单", app: "商店总览"),
                    result(4, "订单", app: "商店"),
                    result(5, "商店 订单"),
                    result(6, "订单中心", app: "商店 订单"),
                    result(7, "商店", app: "订单示例"),
                    result(8, "历史", app: "商店")]
        panel.append(rows, finished: true)
        try panel.typeSearch("商店  订单")
        XCTAssertEqual(titles(panel), ["订单", "商店 订单", "订单中心", "订单列表", "订单", "商店", "历史订单"])
        try panel.typeSearch("订单")
        XCTAssertEqual(titles(panel), ["订单", "订单", "订单列表", "订单中心", "商店", "历史订单", "商店 订单"])
    }
}
