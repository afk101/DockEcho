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

    private func highlights(_ field: NSTextField) -> [String] {
        let text = field.attributedStringValue
        var parts = [String]()
        text.enumerateAttribute(.backgroundColor, in: NSRange(location: 0, length: text.length)) { color, range, _ in
            guard color != nil else { return }
            let font = text.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont
            XCTAssertEqual(font?.fontDescriptor.symbolicTraits.contains(.bold), true)
            XCTAssertNotNil(Range(range, in: text.string))
            parts.append((text.string as NSString).substring(with: range))
        }
        return parts
    }

    func testOriginalTextSpansInBothFieldsNeverIncludeTheScreenLabelOrSplitAGrapheme() throws {
        let panel = open()
        defer { panel.clear() }
        let title = "aß / Cafe\u{301} / 👩🏽‍💻 / BANANA / ﬁle / 订单订单"
        let app = "本屏·订单"
        panel.append([result(1, title, app: app)], finished: true)
        try panel.typeSearch("本屏 订单 SS café 👩 ana ANA na file")
        let ui = LaunchGroupUI(window: panel)
        ui.settle()
        let detail = try XCTUnwrap(ui.controls(NSTextField.self).first { $0.stringValue.hasPrefix(app) })
        let label = try XCTUnwrap(ui.controls(NSTextField.self).first { $0.stringValue == title })
        XCTAssertEqual(highlights(label), ["ß", "Cafe\u{301}", "👩🏽‍💻", "ANANA", "ﬁle", "订单订单"])
        XCTAssertEqual(highlights(detail), ["本屏", "订单"])
        XCTAssertEqual(label.accessibilityValue(), title)
        XCTAssertEqual(detail.accessibilityValue(), app + "  ·  本屏")
        XCTAssertEqual(label.lineBreakMode, .byTruncatingMiddle)
        try panel.typeSearch("ana")
        ui.settle()
        let changed = try XCTUnwrap(ui.controls(NSTextField.self).first { $0.stringValue == title })
        XCTAssertEqual(highlights(changed), ["ANANA"])
        XCTAssertTrue(panel.editingQuery)
    }

    func testPlaceholderAndSharedCellsStayPlainAndMarkedReturnDoesNotChoose() throws {
        let panel = open()
        defer { panel.clear() }
        let window = result(1, "", app: "无标题窗口")
        panel.append([window, result(2, "订单")], finished: false)
        var chosen = [pid_t]()
        panel.onChoose = { chosen.append($0.window.pid) }
        try panel.typeSearch("无标题")
        let emptyTitle = panel.tableView(panel.table, viewFor: nil, row: 0) as? NSTableCellView
        XCTAssertEqual(highlights(try XCTUnwrap(emptyTitle?.textField)), [])
        let editor = try XCTUnwrap(panel.query.currentEditor() as? NSTextView)
        editor.setMarkedText("订单", selectedRange: NSRange(location: 2, length: 0),
                             replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        XCTAssertTrue(editor.hasMarkedText())
        panel.append([result(3, "订单列表")], finished: true)
        try panel.pressSearchKey(kVK_Return)
        XCTAssertTrue(chosen.isEmpty)
        editor.unmarkText()
        try panel.typeSearch("订单")
        try panel.pressSearchKey(kVK_Return)
        XCTAssertEqual(chosen, [2])
        XCTAssertEqual(highlights(try XCTUnwrap(panel.all[1].cell().textField)), [])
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
