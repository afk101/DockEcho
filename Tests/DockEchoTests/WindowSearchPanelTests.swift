import AppKit
import Carbon.HIToolbox
import XCTest
@testable import DockEcho

extension SearchPanel {
    func typeSearch(_ text: String) throws {
        let editor = try XCTUnwrap(query.currentEditor() as? NSTextView)
        XCTAssertTrue(firstResponder === editor)
        editor.insertText(text, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
    }

    func pressSearchKey(_ code: Int) throws {
        let character = try XCTUnwrap([kVK_DownArrow: NSDownArrowFunctionKey, kVK_UpArrow: NSUpArrowFunctionKey,
                                       kVK_Return: 13, kVK_Escape: 27, kVK_ANSI_1: 49, kVK_ANSI_2: 50][code])
        let text = String(try XCTUnwrap(UnicodeScalar(character)))
        let command = code == kVK_ANSI_1 || code == kVK_ANSI_2
        let flags: NSEvent.ModifierFlags = command ? .command : (character > 255 ? [.function, .numericPad] : [])
        let key = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
            timestamp: 0, windowNumber: windowNumber, context: nil, characters: text,
            charactersIgnoringModifiers: text, isARepeat: false, keyCode: UInt16(code)))
        if command { XCTAssertTrue(performKeyEquivalent(with: key)) }
        else { sendEvent(key) }
    }
}

@MainActor
final class WindowSearchPanelTests: XCTestCase {
    private func sample(_ id: Int, _ name: String, _ title: String, remote: Bool = false, minimized: Bool = false) -> WindowSearchResult {
        let app = WindowSearchApp(pid: pid_t(id), bundleID: "org.example.\(id)", name: name)
        let info = WindowInfo(element: AXUIElementCreateApplication(app.pid), windowID: 0,
                              pid: app.pid, title: title, isMinimized: minimized)
        return WindowSearchResult(app: app, window: info, source: remote ? "b" : "a", screenLabel: remote ? "屏幕 2" : "本屏")
    }

    func testTwoSizesTypingCommandsSelectionAndClear() throws {
        _ = NSApplication.shared
        let windows = [
            sample(1, "备忘录", "冬季旅行清单"),
            sample(2, "预览", "海岸线调研 · 图文说明与行程修订记录 · 十二月更新版 · 设计团队参考资料（最终版）.pdf", remote: true, minimized: true),
            sample(3, "文本编辑", "冬季旅行清单", remote: true),
            sample(4, "访达", "旅行照片"),
            sample(5, "日历", "十二月"),
            sample(6, "提醒事项", "本周计划"),
            sample(7, "地图", "收藏地点")
        ]
        for dark in [false, true] {
            let visible = NSRect(x: 0, y: 0, width: dark ? 350 : 980, height: dark ? 290 : 720)
            let frame = try XCTUnwrap(WindowSearchPanel.placement(in: visible))
            XCTAssertTrue(visible.contains(frame))
            let panel = WindowSearchPanel(frame: frame, frontOnly: false, destination: "a")
            panel.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
            XCTAssertEqual(panel.animationBehavior, .none)
            let content = try XCTUnwrap(panel.contentView)
            content.layoutSubtreeIfNeeded()
            XCTAssertTrue(panel.makeFirstResponder(panel.query))
            var picked = [pid_t]()
            panel.onChoose = { picked.append($0.window.pid) }
            var cancelled = false
            panel.onDismiss = { cancelled = true }
            panel.append(Array(windows.prefix(3)), finished: false)
            XCTAssertEqual(panel.table.selectedRow, 0)
            try panel.pressSearchKey(kVK_DownArrow)
            XCTAssertEqual(panel.table.selectedRow, 1)
            panel.append(Array(windows.dropFirst(3)), finished: true)
            XCTAssertEqual(panel.table.selectedRow, 1)
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            content.layoutSubtreeIfNeeded()
            XCTAssertEqual(panel.table.numberOfRows, 7)
            XCTAssertGreaterThan(panel.table.visibleRect.width, frame.width - 40)
            XCTAssertGreaterThan(panel.table.visibleRect.height, frame.height - 125)
            let cell = try XCTUnwrap(panel.table.view(atColumn: 0, row: 1, makeIfNecessary: false) as? NSTableCellView)
            XCTAssertEqual(cell.textField?.stringValue, windows[1].window.title)
            XCTAssertGreaterThan(cell.frame.width, frame.width - 40)
            let title = try XCTUnwrap(cell.textField)
            XCTAssertGreaterThan(title.bounds.width, frame.width / 3)
            XCTAssertTrue(cell.bounds.contains(title.convert(title.bounds, to: cell)))
            try capture(content, dark: dark)
            try panel.pressSearchKey(kVK_Return)
            XCTAssertEqual(picked, [2])
            for _ in 0..<5 { try panel.pressSearchKey(kVK_DownArrow) }
            XCTAssertTrue(panel.table.visibleRect.contains(panel.table.rect(ofRow: 6)))
            try panel.typeSearch("清单")
            XCTAssertEqual(panel.table.numberOfRows, 2)
            try panel.pressSearchKey(kVK_DownArrow)
            try panel.pressSearchKey(kVK_Return)
            try panel.pressSearchKey(kVK_UpArrow)
            try panel.pressSearchKey(kVK_Return)
            XCTAssertEqual(picked, [2, 3, 1])
            try panel.typeSearch("地图")
            try panel.pressSearchKey(kVK_Return)
            XCTAssertEqual(picked.last, 7)
            try panel.typeSearch("完全无关的内容")
            XCTAssertEqual(panel.table.numberOfRows, 0)
            try panel.pressSearchKey(kVK_Return)
            XCTAssertEqual(picked.count, 4)
            try panel.typeSearch(String(repeating: "窗口", count: 60))
            content.layoutSubtreeIfNeeded()
            // visibleRect may include the entire unclipped ancestor on macOS 14+.
            let box = panel.query.convert(panel.query.bounds, to: content)
            XCTAssertGreaterThan(box.width, frame.width / 2)
            XCTAssertTrue(content.bounds.insetBy(dx: 24, dy: 0).contains(box))
            try panel.pressSearchKey(kVK_Escape)
            XCTAssertTrue(cancelled)
            panel.clear()
            XCTAssertTrue(panel.query.stringValue.isEmpty)
            XCTAssertEqual(panel.table.numberOfRows, 0)
            XCTAssertFalse(panel.isVisible)
        }
    }

    func testRefiningAndClearingTextRetainsSameWindowNotTitleOrRow() throws {
        _ = NSApplication.shared
        let frame = try XCTUnwrap(WindowSearchPanel.placement(in: NSRect(x: 0, y: 0, width: 800, height: 500)))
        let panel = WindowSearchPanel(frame: frame, frontOnly: false, destination: "a")
        defer { panel.clear() }
        XCTAssertTrue(panel.makeFirstResponder(panel.query))
        var picked = [pid_t]()
        panel.onChoose = { picked.append($0.window.pid) }
        panel.append([sample(1, "编辑器", "其他项目"), sample(2, "编辑器", "同名项目"),
                      sample(3, "编辑器", "同名项目")], finished: true)
        try panel.pressSearchKey(kVK_DownArrow)
        try panel.pressSearchKey(kVK_DownArrow)
        try panel.typeSearch("编辑 同名")
        XCTAssertEqual(panel.table.selectedRow, 1)
        try panel.pressSearchKey(kVK_Return)
        try panel.typeSearch("")
        XCTAssertEqual(panel.table.selectedRow, 2)
        try panel.pressSearchKey(kVK_Return)
        XCTAssertEqual(picked, [3, 3])
    }

    func testStackedFiltersUseDisplayIDNotLabelAndKeepSelectionWhenMoreResultsArrive() throws {
        _ = NSApplication.shared
        // Deliberately disagree with the sample's 本屏 label: this panel opened on b.
        let panel = WindowSearchPanel(frame: NSRect(origin: .zero, size: WindowSearchLayout.minimum),
                                      frontOnly: false, destination: "b")
        defer { panel.clear() }
        XCTAssertTrue(panel.makeFirstResponder(panel.query))
        var picked = [pid_t]()
        panel.onChoose = { picked.append($0.window.pid) }
        try panel.typeSearch("同名")
        panel.append([sample(1, "编辑器", "同名"), sample(2, "编辑器", "同名", remote: true),
                      sample(3, "编辑器", "同名", minimized: true),
                      sample(4, "编辑器", "同名", remote: true, minimized: true),
                      sample(5, "编辑器", "同名", remote: true, minimized: true)], finished: false)
        let content = try XCTUnwrap(panel.contentView)
        content.layoutSubtreeIfNeeded()
        for button in [panel.localOnly, panel.minimizedOnly] {
            XCTAssertEqual(button.state, .off)
            XCTAssertGreaterThanOrEqual(button.frame.width, button.intrinsicContentSize.width)
            XCTAssertTrue(content.bounds.contains(button.convert(button.bounds, to: content)))
        }
        try panel.pressSearchKey(kVK_ANSI_2)
        XCTAssertEqual(panel.table.numberOfRows, 3)
        try panel.pressSearchKey(kVK_DownArrow)
        try panel.pressSearchKey(kVK_DownArrow)
        try panel.pressSearchKey(kVK_ANSI_1)
        XCTAssertEqual(panel.table.numberOfRows, 2)
        XCTAssertEqual(panel.table.selectedRow, 1)
        panel.append([sample(6, "日历", "同名", remote: true), sample(7, "日历", "同名", minimized: true),
                      sample(8, "日历", "同名", remote: true, minimized: true),
                      sample(9, "日历", "其他", remote: true, minimized: true)], finished: true)
        XCTAssertEqual(panel.status.stringValue, "3 个窗口")
        XCTAssertEqual(panel.table.selectedRow, 1)
        try panel.pressSearchKey(kVK_Return)
        panel.minimizedOnly.performClick(nil)
        XCTAssertEqual(panel.table.numberOfRows, 5)
        panel.localOnly.performClick(nil)
        XCTAssertEqual(panel.table.numberOfRows, 8)
        XCTAssertEqual(panel.query.stringValue, "同名")
        try panel.pressSearchKey(kVK_Return)
        XCTAssertEqual(picked, [5, 5])
    }

    private func capture(_ content: NSView, dark: Bool) throws {
        guard ProcessInfo.processInfo.environment["DOCKECHO_CAPTURE_SEARCH"] == "1" else { return }
        let bitmap = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
        content.cacheDisplay(in: content.bounds, to: bitmap)
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(".build/window-search")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try png.write(to: folder.appendingPathComponent(dark ? "compact-dark.png" : "light.png"))
    }
}
