import AppKit
import Carbon.HIToolbox
import XCTest
@testable import DockEcho

@MainActor
func renderRecovery(_ view: NSView, _ name: String, dark: Bool) throws {
    XCTAssertEqual(view.window?.isVisible, false)
    view.window?.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    view.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.08))
    view.layoutSubtreeIfNeeded()
    guard ProcessInfo.processInfo.environment["DOCKECHO_RECOVERY_RENDER"] == "1" else { return }
    let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.effectiveAppearance.performAsCurrentDrawingAppearance {
        view.cacheDisplay(in: view.bounds, to: bitmap)
        view.cacheDisplay(in: view.bounds, to: bitmap)
    }
    let output = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent(".build/offscreen-7658814243/evidence")
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: output.appendingPathComponent(name + ".png"))
    print("AppKit:", name, bitmap.pixelsWide, bitmap.pixelsHigh)
}

@MainActor
final class OffscreenPanelTests: XCTestCase {
    func testKeyboardStableSelectionFilteringAndScrubInBothSizes() throws {
        _ = NSApplication.shared
        let f = PairFixture()
        let choices = f.members.enumerated().map { index, member in
            let window = PairWindow(owner: WindowSearchApp(pid: member.owner.pid, bundleID: "sample", name: "预览"),
                                    target: member.target)
            let frame = CGRect(x: 1550 + index * 125, y: -200, width: index == 2 ? 1680 : 520, height: 380)
            return OffscreenWindow(window: window, original: frame, goal: index == 2 ? f.original[0] : frame,
                                   title: index == 2 ? "行程规划 · 设计评审 · 新增文档与会议纪要归档.pdf" : "工作记录.pdf")
        }
        for dark in [false, true] {
            let area = NSRect(x: 0, y: 0, width: dark ? 350 : 900, height: dark ? 310 : 720)
            let frame = try XCTUnwrap(SearchPanel.placement(in: area))
            let panel = OffscreenPanel(frame: frame, keepSize: false)
            let content = try XCTUnwrap(panel.contentView)
            content.layoutSubtreeIfNeeded()
            XCTAssertTrue(panel.makeFirstResponder(panel.query))
            XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
            var selected: [CGWindowID] = []
            panel.onChoose = { selected.append($0.window.target.windowID) }
            panel.onDismiss = { [weak panel] in panel?.clear() }
            panel.append(Array(choices.prefix(2)), finished: false)
            try panel.pressSearchKey(kVK_DownArrow)
            panel.append([choices[2]], finished: true)
            XCTAssertEqual(panel.table.selectedRow, 1)
            try renderRecovery(content, dark ? "compact-dark" : "picker-light", dark: dark)
            let cell = try XCTUnwrap(panel.table.view(atColumn: 0, row: 1, makeIfNecessary: false) as? NSTableCellView)
            XCTAssertTrue(cell.toolTip?.contains("#2") == true)
            XCTAssertEqual(cell.textField?.stringValue, "工作记录.pdf")
            try panel.pressSearchKey(kVK_Return)
            try panel.pressSearchKey(kVK_UpArrow)
            try panel.pressSearchKey(kVK_Return)
            try panel.typeSearch("预览 归档")
            try panel.pressSearchKey(kVK_Return)
            try panel.typeSearch("无此窗口")
            XCTAssertEqual(panel.empty.stringValue, "没有匹配的窗口")
            try panel.pressSearchKey(kVK_Return)
            XCTAssertEqual(selected, [2, 1, 3])
            try panel.pressSearchKey(kVK_Escape)
            XCTAssertNil(cell.toolTip)
            XCTAssertEqual(cell.textField?.stringValue, "")
            XCTAssertTrue(panel.filtered.isEmpty && panel.query.stringValue.isEmpty)
            XCTAssertEqual(panel.table.numberOfRows, 0)
        }
    }

    func testEmptyNoAccessAndNonactivatingFeedback() throws {
        _ = NSApplication.shared
        let rect = NSRect(x: 0, y: 0, width: 340, height: 270)
        let panel = OffscreenPanel(frame: rect, keepSize: true)
        panel.append([], finished: true)
        XCTAssertFalse(panel.empty.isHidden)
        XCTAssertTrue(panel.empty.stringValue.contains("没有可移回"))
        try renderRecovery(XCTUnwrap(panel.contentView), "empty-dark", dark: true)
        panel.unavailable("需要辅助功能权限")
        XCTAssertEqual(panel.status.stringValue, "未读取窗口")
        panel.clear()
        for result in [OffscreenWindow.Result.moved, .resized, .unavailable, .rejected] {
            let notice = MoveUndoPanel(recovery: result)
            XCTAssertNil(notice.button)
            XCTAssertTrue(notice.ignoresMouseEvents)
            XCTAssertFalse(notice.canBecomeKey || notice.canBecomeMain)
            XCTAssertTrue(notice.place(in: rect, nearBottom: true))
            let dark = result == .resized || result == .rejected
            try renderRecovery(XCTUnwrap(notice.contentView), "result-\(result)", dark: dark)
        }
    }
}
