import AppKit
import Carbon.HIToolbox
import XCTest
@testable import DockEcho

extension MenuSearchPanel {
    func type(_ text: String) throws {
        let editor = try XCTUnwrap(query.currentEditor() as? NSTextView)
        XCTAssertTrue(firstResponder === editor)
        editor.insertText(text, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
    }

    func press(_ code: Int) throws {
        let scalar = try XCTUnwrap([kVK_DownArrow: NSDownArrowFunctionKey, kVK_UpArrow: NSUpArrowFunctionKey,
                                    kVK_Return: 13, kVK_Escape: 27, kVK_ANSI_C: 99][code])
        let text = String(try XCTUnwrap(UnicodeScalar(scalar)))
        let flags: NSEvent.ModifierFlags = scalar > 255 ? [.function, .numericPad] : (code == kVK_ANSI_C ? .command : [])
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
            timestamp: 0, windowNumber: windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text,
            isARepeat: false, keyCode: UInt16(code)))
        if code == kVK_ANSI_C { XCTAssertTrue(performKeyEquivalent(with: event)) }
        else { sendEvent(event) }
    }
}

@MainActor
func drawMenuView(_ view: NSView, name: String, dark: Bool) throws {
    guard ProcessInfo.processInfo.environment["DOCKECHO_MENU_RENDER"] == "1" else { return }
    let window = try XCTUnwrap(view.window)
    XCTAssertFalse(window.isVisible)
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    RunLoop.main.run(until: Date().addingTimeInterval(0.08))
    view.layoutSubtreeIfNeeded()
    let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: bitmap)
    let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
    let directory = MenuSearchReceiver.folder.appendingPathComponent("evidence")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try data.write(to: directory.appendingPathComponent(name + ".png"))
    print("离屏实绘：", name, bitmap.pixelsWide, bitmap.pixelsHigh)
}

@MainActor final class MenuSearchPanelTests: XCTestCase {
    private func panel(_ width: CGFloat) throws -> MenuSearchPanel {
        _ = NSApplication.shared
        let frame = try XCTUnwrap(MenuSearchPanel.placement(in: NSRect(x: 0, y: 0, width: width, height: 500)))
        let panel = MenuSearchPanel(frame: frame, application: "插画设计与排版工具专业版")
        panel.contentView?.layoutSubtreeIfNeeded()
        XCTAssertTrue(panel.makeFirstResponder(panel.query))
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
        XCTAssertEqual(panel.animationBehavior, .none)
        XCTAssertFalse(panel.isVisible)
        return panel
    }

    func testChineseCompositionNavigationReadOnlyReturnCopyAndScrub() throws {
        for width: CGFloat in [304, 600] {
            let panel = try panel(width)
            let editor = try XCTUnwrap(panel.query.currentEditor() as? NSTextView)
            var copies = [String]()
            panel.copyShortcut = { copies.append($0); return true }
            panel.onDismiss = { [weak panel] in panel?.clear() }
            let long = "导出适用于大幅印刷与海报制作的高分辨率图像…"
            let rows = [
                MenuCommand(parents: ["文件", "图像"], name: "导出…", shortcut: "⇧⌘E", enabled: true),
                MenuCommand(parents: ["文件", "文本"], name: "导出…", shortcut: "⌃⌥E", enabled: false),
                MenuCommand(parents: ["文件", "导出为", "图像"], name: long, shortcut: "⌃⌥⇧⌘P", enabled: nil),
                MenuCommand(parents: ["编辑"], name: "全选", shortcut: nil, enabled: true)
            ]
            editor.setMarkedText("dao", selectedRange: NSRange(location: 3, length: 0),
                                 replacementRange: NSRange(location: 0, length: 0))
            XCTAssertTrue(editor.hasMarkedText())
            for selector in [#selector(NSResponder.moveDown(_:)), #selector(NSResponder.insertNewline(_:)),
                             #selector(NSResponder.cancelOperation(_:))] {
                XCTAssertFalse(panel.control(panel.query, textView: editor, doCommandBy: selector))
            }
            editor.unmarkText()
            try panel.type("导出")
            panel.display(.commands(rows, partial: true))
            XCTAssertEqual(panel.filtered.count, 3)
            XCTAssertTrue(panel.status.stringValue.contains("部分结果"))
            try panel.press(kVK_DownArrow)
            let view = try XCTUnwrap(panel.contentView)
            RunLoop.main.run(until: Date().addingTimeInterval(0.06))
            view.layoutSubtreeIfNeeded()
            let cell = try XCTUnwrap(panel.table.view(atColumn: 0, row: 2, makeIfNecessary: true) as? MenuCommandCell)
            XCTAssertEqual(cell.textField?.stringValue, long)
            XCTAssertEqual(cell.toolTip, rows[2].path)
            XCTAssertEqual(cell.textField?.accessibilityLabel(), rows[2].path)
            XCTAssertEqual(cell.state.stringValue, "状态未知")
            for field in [cell.key, cell.state, cell.path, try XCTUnwrap(cell.textField)] {
                XCTAssertTrue(cell.bounds.contains(field.convert(field.bounds, to: cell)), "\(field.frame)")
            }
            XCTAssertGreaterThan(cell.textField!.bounds.width, 80)
            XCTAssertGreaterThan(panel.query.bounds.width, 100)
            try drawMenuView(view, name: width == 304 ? "compact" : "wide", dark: width == 304)
            try panel.press(kVK_Return)
            XCTAssertTrue(copies.isEmpty)
            XCTAssertEqual(panel.table.selectedRow, 1)
            try panel.press(kVK_ANSI_C)
            XCTAssertEqual(copies, ["⌃⌥E"])
            cell.key.performClick(nil)
            XCTAssertEqual(copies, ["⌃⌥E", "⌃⌥⇧⌘P"])
            try panel.type("没有这个命令")
            XCTAssertTrue(panel.filtered.isEmpty)
            XCTAssertEqual(panel.empty.stringValue, "没有匹配的命令")
            try panel.press(kVK_ANSI_C)
            XCTAssertEqual(copies.count, 2)
            try panel.type("文件 文本")
            XCTAssertEqual(panel.filtered.map(\.shortcut), ["⌃⌥E"])
            try panel.press(kVK_Escape)
            panel.display(.commands(rows, partial: false))
            XCTAssertTrue(panel.filtered.isEmpty)
            XCTAssertTrue(panel.scope.stringValue.isEmpty && panel.query.stringValue.isEmpty && editor.string.isEmpty)
            XCTAssertTrue(cell.textField!.stringValue.isEmpty && cell.key.title.isEmpty && cell.path.stringValue.isEmpty)
            XCTAssertNil(cell.toolTip)
            XCTAssertNil(cell.key.action)
        }
    }

    func testReadFailuresAreActionableAndNotReplacedByTyping() throws {
        for (result, message) in [(MenuSearchResult.noAccess, "辅助功能"), (.timedOut, "超时"),
                                  (.unreadable, "没有可读取"), (.commands([], partial: false), "没有可搜索")] {
            let panel = try panel(304)
            panel.display(result)
            try panel.type("导出")
            XCTAssertTrue(panel.empty.stringValue.contains(message))
            XCTAssertTrue(panel.filtered.isEmpty)
            panel.contentView?.layoutSubtreeIfNeeded()
            XCTAssertTrue(panel.contentView!.bounds.contains(panel.empty.frame))
            panel.clear()
        }
    }
}
