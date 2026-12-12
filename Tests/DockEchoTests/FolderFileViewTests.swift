import AppKit
import Carbon.HIToolbox
import XCTest
@testable import DockEcho

extension FolderPreviewTests {
    @MainActor func testPageControlsRemainAccessibleAtMinimumWidthAndClearOnReset() throws {
        _ = NSApplication.shared
        let file = try makePreviewFolder().appendingPathComponent(String(repeating: "长标题", count: 18) + ".pdf")
        try samplePDF(file)
        let result = try XCTUnwrap(FolderFilePage.render(try XCTUnwrap(FolderLocalFile(listed: file)), page: 1))
        for size in [NSSize(width: FolderPanelMetrics.minimumWidth, height: 98), NSSize(width: 520, height: 458)] {
            let view = FolderFileView(frame: NSRect(origin: .zero, size: size))
            let window = DockPopoverPanel(content: view)
            window.setContentSize(size)
            view.show(result, name: file.lastPathComponent, page: 1)
            view.layoutSubtreeIfNeeded()
            XCTAssertFalse(window.isVisible)
            XCTAssertEqual(view.title.lineBreakMode, .byTruncatingMiddle)
            XCTAssertEqual(view.title.toolTip, file.lastPathComponent)
            XCTAssertNotNil(view.image.image)
            XCTAssertGreaterThan(view.image.frame.height, 0)
            let center = NSPoint(x: view.scroll.frame.midX, y: view.scroll.frame.midY)
            let hit = try XCTUnwrap(view.hitTest(view.convert(center, to: view.superview)))
            XCTAssertTrue(hit === view.scroll || hit.isDescendant(of: view.scroll), "Scroll target: \(hit)")
            let buttons = view.subviews.compactMap { $0 as? NSButton }
            XCTAssertEqual(buttons.count, 5)
            XCTAssertTrue(buttons.allSatisfy { !$0.isHidden && view.bounds.contains($0.frame) &&
                $0.refusesFirstResponder && $0.accessibilityLabel()?.isEmpty == false })
            var requests = [Int]()
            view.onPage = { requests.append($0) }
            view.turnPage(by: -1)
            try XCTUnwrap(buttons.first { $0.toolTip?.contains("下一页") == true }).performClick(nil)
            XCTAssertEqual(requests, [2])
            view.zoom(inward: true)
            XCTAssertGreaterThan(view.scroll.magnification, 1)
            view.reset("无法预览")
            XCTAssertEqual(view.scroll.magnification, 1)
            XCTAssertNil(view.image.image)
            XCTAssertNil(view.title.toolTip)
            XCTAssertTrue(view.title.stringValue.isEmpty && view.scroll.isHidden)
            XCTAssertFalse(view.image.accessibilityLabel()?.contains(file.lastPathComponent) == true)
        }
    }
}

extension FolderPreviewTests {
    @MainActor func sendFileKey(_ panel: FolderPreviewPanel, _ code: Int, flags: NSEvent.ModifierFlags = [],
                               repeatKey: Bool = false, characters: String = "") throws {
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
            timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: characters,
            charactersIgnoringModifiers: characters, isARepeat: repeatKey, keyCode: UInt16(code)))
        panel.content.table.keyDown(with: event)
    }

    @MainActor func focusFolderList(_ panel: FolderPreviewPanel) throws {
        XCTAssertFalse(panel.isVisible)
        // Model only the system's key-window bit. The native button and responder chain stay real and offscreen.
        panel.content.table.keyWindow = { [weak panel] in $0 === panel }
        let button = try XCTUnwrap(panel.content.subviews.compactMap { $0 as? FolderButton }.first)
        button.performClick(nil)
        XCTAssertTrue(panel.firstResponder === panel.content.table)
        XCTAssertTrue(panel.content.table.ownsKeyboard)
    }

    @MainActor func testSpaceNeedsKeyboardButtonSelectionAndUnmodifiedNonrepeatEvent() throws {
        _ = NSApplication.shared
        let panel = FolderPreviewPanel()
        let root = try makePreviewFolder()
        let files = (1...80).map { root.appendingPathComponent("图 \($0).png", isDirectory: false) }
        let list = panel.content, table = list.table
        let bounds = NSRect(x: 0, y: 0, width: 270, height: 246)
        let anchor = NSRect(x: 0, y: 0, width: 44, height: 48)
        let frame = try XCTUnwrap(FolderPreviewPanel.frame(visible: bounds, anchor: anchor, edge: .bottom, count: 80))
        panel.setFrame(frame, display: false)
        list.show(folder: root, items: files, sort: .name, previewFiles: true)
        list.layoutSubtreeIfNeeded()
        var toggles = 0
        list.onPreview = { toggles += 1 }
        table.selectVisibleRow()
        XCTAssertFalse(table.ownsKeyboard)
        try sendFileKey(panel, kVK_Space)
        XCTAssertEqual(toggles, 0)
        try focusFolderList(panel)
        table.deselectAll(nil)
        try sendFileKey(panel, kVK_Space)
        XCTAssertEqual(toggles, 0)
        try sendFileKey(panel, kVK_End)
        XCTAssertEqual(table.selectedRow, 79)
        for flags in [NSEvent.ModifierFlags.command, .control, .option, .shift] {
            try sendFileKey(panel, kVK_Space, flags: flags)
        }
        try sendFileKey(panel, kVK_Space, repeatKey: true)
        XCTAssertEqual(toggles, 0)
        try sendFileKey(panel, kVK_Space, characters: " ")
        XCTAssertEqual(toggles, 1)
        let old = table.visibleRect
        list.setPreviewing(true)
        let large = try XCTUnwrap(FolderPreviewPanel.frame(visible: bounds, anchor: anchor, edge: .bottom,
                                                            count: 80, previewing: true))
        XCTAssertTrue(bounds.contains(large))
        panel.setFrame(large, display: false)
        list.layoutSubtreeIfNeeded()
        XCTAssertTrue(table.ownsKeyboard)
        XCTAssertEqual(table.visibleRect, old)
        table.keyWindow = { _ in false }
        try sendFileKey(panel, kVK_Space)
        XCTAssertEqual(toggles, 1)
        list.clear()
        XCTAssertFalse(list.isPreviewing || table.ownsKeyboard)
        XCTAssertFalse(panel.isVisible)
    }
}
