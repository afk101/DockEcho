import AppKit
import Carbon.HIToolbox
import XCTest
@testable import DockEcho

extension FolderPreviewTests {
    @MainActor func filterKey(_ panel: FolderPreviewPanel, _ code: Int, _ text: String,
                              flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
            windowNumber: panel.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text,
            isARepeat: false, keyCode: UInt16(code)))
    }

    @MainActor func editFilter(_ panel: FolderPreviewPanel, _ text: String) throws {
        let field = try XCTUnwrap(panel.content.subviews.compactMap { $0 as? NSSearchField }.first)
        XCTAssertTrue(panel.performKeyEquivalent(with: try filterKey(panel, kVK_ANSI_F, "f", flags: .command)))
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.insertText(text, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        XCTAssertEqual(panel.content.query, text)
    }

    @MainActor func leaveFilter(_ panel: FolderPreviewPanel) throws {
        panel.sendEvent(try filterKey(panel, kVK_DownArrow, "\u{f701}", flags: [.function, .numericPad]))
        XCTAssertTrue(panel.content.table.ownsKeyboard)
    }

    @MainActor func testFilterKeyboardMarkedTextAndEscFromBothResponders() throws {
        _ = NSApplication.shared
        let root = try makePreviewFolder()
        let pdf = root.appendingPathComponent("校样 最终版.pdf")
        try samplePDF(pdf)
        let other = try newSubfolder("资料", in: root)
        let listing = try readLevel(FolderLocation(root: root))
        let panel = FolderPreviewPanel(), find = try filterKey(panel, kVK_ANSI_F, "f", flags: .command)
        panel.setContentSize(NSSize(width: 332, height: 174))
        let view = panel.content, table = view.table
        let field = try XCTUnwrap(view.subviews.compactMap { $0 as? NSSearchField }.first)
        var closes = 0
        table.onDismiss = { closes += 1 }
        table.onNavigate = { _ in XCTFail("编辑时不应切层") }
        view.onPreview = { XCTFail("编辑时不应预览") }
        view.show(folder: root, items: listing.items, sort: .name, level: listing.level)
        try focusFolderList(panel)
        XCTAssertTrue(field.isHidden)
        XCTAssertFalse(panel.performKeyEquivalent(with: find))
        view.clear()
        view.show(folder: root, items: listing.items, sort: .name, previewFiles: true,
                  level: listing.level, filterScope: .fullName)
        view.layoutSubtreeIfNeeded()
        XCTAssertFalse(field.isHidden || table.ownsKeyboard)
        XCTAssertFalse(panel.performKeyEquivalent(with: find))
        XCTAssertEqual(field.accessibilityLabel(), "筛选本层")
        XCTAssertNil(field.recentsAutosaveName)
        XCTAssertEqual(field.maximumRecents, 0)
        XCTAssertTrue(table.items.contains(other))
        try focusFolderList(panel)
        XCTAssertFalse(panel.performKeyEquivalent(with: try filterKey(panel, kVK_ANSI_F, "f", flags: [.command, .shift])))
        XCTAssertTrue(panel.performKeyEquivalent(with: find))
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        let frame = panel.frame
        editor.setMarkedText("jiaoyang", selectedRange: NSRange(location: 8, length: 0),
                             replacementRange: NSRange(location: 0, length: 0))
        XCTAssertTrue(editor.hasMarkedText())
        XCTAssertEqual(table.items, listing.items)
        XCTAssertFalse(panel.performKeyEquivalent(with: find))
        for command in [#selector(NSResponder.moveDown(_:)), #selector(NSResponder.insertNewline(_:)),
                        #selector(NSResponder.cancelOperation(_:))] {
            XCTAssertFalse(view.control(field, textView: editor, doCommandBy: command))
        }
        editor.insertText("校样", replacementRange: editor.markedRange())
        XCTAssertFalse(editor.hasMarkedText())
        panel.sendEvent(try filterKey(panel, kVK_Space, " "))
        XCTAssertEqual(view.query, "校样 ")
        editor.insertText("pdf", replacementRange: editor.selectedRange())
        XCTAssertEqual(view.query, "校样 pdf")
        XCTAssertEqual(table.items, [pdf])
        XCTAssertEqual(panel.frame, frame)
        XCTAssertFalse(table.ownsKeyboard)
        try leaveFilter(panel)
        XCTAssertEqual(table.selectedRow, 0)
        try sendFileKey(panel, kVK_Escape)
        XCTAssertEqual(table.items, listing.items)
        XCTAssertEqual(closes, 0)
        try editFilter(panel, "不存在的项目")
        XCTAssertTrue(table.items.isEmpty)
        XCTAssertTrue(view.subviews.compactMap { $0 as? NSTextField }.contains { !$0.isHidden && $0.stringValue == "没有匹配的项目" })
        panel.sendEvent(try filterKey(panel, kVK_Escape, "\u{1b}"))
        XCTAssertEqual(field.stringValue, "")
        XCTAssertEqual(table.items, listing.items)
        XCTAssertEqual(closes, 0)
        panel.sendEvent(try filterKey(panel, kVK_Escape, "\u{1b}"))
        XCTAssertEqual(closes, 1)
        view.clear()
        XCTAssertTrue(field.isHidden && field.recentSearches.isEmpty && view.query.isEmpty)
        XCTAssertNil(field.currentEditor())
        XCTAssertEqual(editor.string, "")
    }

    @MainActor func testFilterThreeEdgesLongNamesAndSingleRowAtMinimumWidth() throws {
        _ = NSApplication.shared
        let root = try makePreviewFolder()
        let folder = try newSubfolder("春季特刊（设计与印厂联合确认稿）", in: root)
        let child = try newSubfolder("平面设计 · 春季特刊（首轮送审）", in: folder)
        let listing = try readLevel(FolderLocation(root: folder))
        let panel = FolderPreviewPanel(), view = panel.content
        let visible = NSRect(x: 0, y: 0, width: 272, height: 220)
        for edge in [DockOrientation.bottom, .left, .right] {
            let x: CGFloat = edge == .right ? 192 : 0
            let anchor = NSRect(x: x, y: 0, width: 80, height: 52)
            let frame = try XCTUnwrap(FolderPreviewPanel.frame(visible: visible, anchor: anchor, edge: edge,
                                                              count: 1, filtering: true))
            XCTAssertTrue(frame.width >= FolderPanelMetrics.minimumWidth && visible.contains(frame))
            XCTAssertFalse(frame.intersects(anchor))
            panel.setFrame(frame, display: false)
            view.show(folder: folder, items: listing.items, sort: .name, level: listing.level, parents: [root, root],
                      filterScope: .stem)
            view.layoutSubtreeIfNeeded()
            let field = try XCTUnwrap(view.subviews.compactMap { $0 as? NSSearchField }.first)
            XCTAssertTrue(view.bounds.contains(field.frame))
            XCTAssertFalse(field.frame.intersects(view.scroll.frame))
            XCTAssertEqual(view.table.visibleRect.height, FolderPanelMetrics.row)
            let cell = try XCTUnwrap(view.table.view(atColumn: 0, row: 0, makeIfNecessary: true) as? NSTableCellView)
            XCTAssertEqual(cell.toolTip, child.path)
            XCTAssertEqual(cell.textField?.lineBreakMode, .byTruncatingMiddle)
            XCTAssertEqual(cell.textField?.stringValue, child.lastPathComponent)
            for button in view.subviews.compactMap({ $0 as? FolderButton }) {
                XCTAssertFalse(button.frame.intersects(field.frame))
            }
            view.clear()
        }
    }
}
