import AppKit
import Carbon.HIToolbox
import XCTest
@testable import DockEcho

/// 保留 AppKit 的列表和第一响应者，窗口不置前，也不用系统剪贴板。
private final class ClipboardPanel: FileTray {
    var focused = true
    var presented = false
    override var isKeyWindow: Bool { focused }
    override var isVisible: Bool { presented }
    override func makeKeyAndOrderFront(_ sender: Any?) { presented = true }
    override func orderOut(_ sender: Any?) { presented = false; super.orderOut(sender) }

    func command(_ key: String, flags: NSEvent.ModifierFlags = .command,
                 repeated: Bool = false, window: NSWindow? = nil) throws -> Bool {
        let code = key == "v" ? kVK_ANSI_V : kVK_ANSI_C
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
            timestamp: 0, windowNumber: (window ?? self).windowNumber, context: nil, characters: key,
            charactersIgnoringModifiers: key, isARepeat: repeated, keyCode: UInt16(code)))
        return performKeyEquivalent(with: event)
    }
}

@MainActor final class FileTrayClipboardTests: XCTestCase {
    private func withPanel(_ verify: (TrayCopyFixture, ClipboardPanel, NSPasteboard) throws -> Void) throws {
        _ = NSApplication.shared
        let f = try TrayCopyFixture()
        f.defaults.set(true, forKey: FileTrayConstants.enabledKey)
        f.defaults.set(true, forKey: FileTrayConstants.clipboardKey)
        let panel = ClipboardPanel(store: FileTrayStore(), defaults: f.defaults)
        let board = NSPasteboard.withUniqueName()
        defer { panel.close(); board.releaseGlobally() }
        panel.tray.table.pasteboard = { board }
        panel.show(on: nil)
        XCTAssertTrue(panel.firstResponder === panel.tray.table)
        try verify(f, panel, board)
    }

    func testPasteTwiceThenCopyOnlySelectedOriginalToAnIndependentReceiver() throws {
        try withPanel { f, panel, board in
            let files = try [f.file("交付 清单.txt", bytes: Data("第一份".utf8)),
                             f.file("参考.txt", bytes: Data("第二份".utf8))]
            let table = panel.tray.table
            XCTAssertTrue(board.writeObjects(files as [NSURL]))
            let revision = board.changeCount
            for _ in 0..<2 {
                XCTAssertTrue(try panel.command("v"))
                XCTAssertEqual(panel.tray.store.items.map(\.url), files)
                XCTAssertEqual(table.numberOfRows, 2)
                XCTAssertEqual(board.changeCount, revision)
            }
            XCTAssertTrue(table.accessibilityHelp()?.contains("⌘V") == true)
            table.selectRowIndexes([1], byExtendingSelection: false)
            XCTAssertTrue(try panel.command("c"))
            XCTAssertGreaterThan(board.changeCount, revision)
            let received = try XCTUnwrap(board.readObjects(forClasses: [NSURL.self],
                options: [.urlReadingFileURLsOnly: true]) as? [URL])
            XCTAssertEqual(received, [files[1]])
            let directory = try f.folder("接收")
            for url in received {
                try FileManager.default.copyItem(at: url, to: directory.appendingPathComponent(url.lastPathComponent))
            }
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["参考.txt"])
            XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent("参考.txt")), Data("第二份".utf8))
            XCTAssertEqual(try files.map { try Data(contentsOf: $0) }, ["第一份", "第二份"].map { Data($0.utf8) })
            XCTAssertEqual(table.selectedRowIndexes, [1])
        }
    }

    func testInvalidSelectionNeverClearsOrRewritesPreviousClipboard() throws {
        try withPanel { f, panel, board in
            let a = try f.file("甲.txt"), b = try f.file("乙.txt")
            XCTAssertTrue(panel.tray.store.add([a, b]))
            let table = panel.tray.table
            XCTAssertTrue(board.setString("原有内容", forType: .string))
            let revision = board.changeCount
            @MainActor func expectUnchanged(line: UInt = #line) throws {
                let selected = table.selectedRowIndexes
                XCTAssertTrue(try panel.command("c"), line: line)
                XCTAssertEqual(board.changeCount, revision, line: line)
                XCTAssertEqual(board.string(forType: .string), "原有内容", line: line)
                XCTAssertEqual(table.selectedRowIndexes, selected, line: line)
            }
            try expectUnchanged()
            let fm = FileManager.default
            try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: b.path)
            table.selectRowIndexes([0, 1], byExtendingSelection: false)
            try expectUnchanged()
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: b.path)
            try fm.moveItem(at: b, to: f.root.appendingPathComponent("原件"))
            table.selectRowIndexes([0, 1], byExtendingSelection: false)
            try expectUnchanged()
            try Data("同名新文件".utf8).write(to: b)
            table.selectRowIndexes([0, 1], byExtendingSelection: false)
            try expectUnchanged()
            panel.tray.store.remove(at: [1])
            XCTAssertTrue(table.selectedRowIndexes.isEmpty)
            try expectUnchanged()
        }
    }

    func testOnlyCompleteFileURLBatchesEnterThroughStandardActions() throws {
        try withPanel { f, panel, board in
            let file = try f.file(), folder = try f.folder("本机文件夹")
            let link = f.root.appendingPathComponent("符号链接")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
            let web = try XCTUnwrap(NSURL(string: "https://example.invalid/"))
            var components = try XCTUnwrap(URLComponents(url: file, resolvingAgainstBaseURL: false))
            components.host = "example.invalid"
            let remote = try XCTUnwrap(components.url) as NSURL
            let image = NSPasteboardItem()
            image.setData(Data([0]), forType: .png)
            let table = panel.tray.table
            let mixed: [NSPasteboardWriting] = [file.absoluteString as NSString, web, remote, image,
                                                link as NSURL, f.root.appendingPathComponent("不存在") as NSURL]
            for other in mixed {
                board.clearContents()
                XCTAssertTrue(board.writeObjects([file as NSURL, other]))
                let revision = board.changeCount
                XCTAssertTrue(table.tryToPerform(#selector(NSText.paste(_:)), with: nil))
                XCTAssertTrue(panel.tray.store.items.isEmpty)
                XCTAssertEqual(board.changeCount, revision)
            }
            board.clearContents()
            XCTAssertTrue(board.writeObjects([folder, file, folder] as [NSURL]))
            XCTAssertTrue(table.tryToPerform(#selector(NSText.paste(_:)), with: nil))
            XCTAssertEqual(panel.tray.store.items.map(\.url), [folder, file])
            table.selectAll(nil)
            XCTAssertTrue(table.tryToPerform(#selector(NSText.copy(_:)), with: nil))
            XCTAssertEqual(FileDrop.urls(from: board), [folder, file])
        }
    }

    func testLocalhostReferenceWithTextAlternativeUsesOnlyTheFileURL() throws {
        try withPanel { f, panel, board in
            let file = try f.file("本机样例.txt")
            var parts = try XCTUnwrap(URLComponents(url: file, resolvingAgainstBaseURL: false))
            parts.host = "localhost"
            let item = NSPasteboardItem()
            XCTAssertTrue(item.setString(try XCTUnwrap(parts.string), forType: .fileURL))
            XCTAssertTrue(item.setString("与文件路径无关的说明", forType: .string))
            XCTAssertTrue(board.writeObjects([item]))
            XCTAssertTrue(try panel.command("v"))
            XCTAssertEqual(panel.tray.store.items.map(\.url), [file])
            board.clearContents()
            XCTAssertTrue(board.writeObjects([file as NSURL]))
            XCTAssertTrue(try panel.command("v"))
            XCTAssertEqual(panel.tray.store.items.map(\.url), [file])
        }
    }

    func testNoClipboardLookupOutsideFocusedListAndFieldEditorKeepsText() throws {
        try withPanel { f, panel, board in
            let table = panel.tray.table
            let a = try f.file("甲.txt"), b = try f.file("乙.txt")
            XCTAssertTrue(panel.tray.store.add([a]))
            table.selectAll(nil)
            XCTAssertTrue(board.writeObjects([b as NSURL]))
            let revision = board.changeCount
            table.pasteboard = { XCTFail("不应访问剪贴板"); return board }
            @MainActor func inactive() throws {
                for key in ["v", "c"] { XCTAssertFalse(try panel.command(key)) }
                _ = table.tryToPerform(#selector(NSText.copy(_:)), with: nil)
                _ = table.tryToPerform(#selector(NSText.paste(_:)), with: nil)
                XCTAssertEqual(board.changeCount, revision)
                XCTAssertEqual(panel.tray.store.items.map(\.url), [a])
            }
            let field = NSTextField(string: "普通文字")
            panel.tray.addSubview(field)
            XCTAssertTrue(panel.makeFirstResponder(field))
            let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
            try inactive()
            let text = NSPasteboard.withUniqueName()
            defer { text.releaseGlobally() }
            editor.selectAll(nil)
            XCTAssertTrue(editor.writeSelection(to: text, types: editor.writablePasteboardTypes))
            XCTAssertEqual(text.string(forType: .string), "普通文字")
            editor.setSelectedRange(NSRange(location: 4, length: 0))
            XCTAssertTrue(editor.readSelection(from: text))
            XCTAssertEqual(editor.string, "普通文字普通文字")
            XCTAssertTrue(panel.makeFirstResponder(table))
            XCTAssertFalse(try panel.command("v", window: NSWindow()))
            XCTAssertFalse(try panel.command("v", flags: [.option, .command]))
            _ = try panel.command("c", repeated: true)
            panel.focused = false
            try inactive()
            panel.focused = true
            f.defaults.set(false, forKey: FileTrayConstants.clipboardKey)
            try inactive()
            f.defaults.set(true, forKey: FileTrayConstants.clipboardKey)
            panel.hide()
            try inactive()
            panel.show(on: nil)
            f.defaults.set(true, forKey: PreviewPrivacyKeys.presentation)
            try inactive()
            f.defaults.set(false, forKey: PreviewPrivacyKeys.presentation)
            panel.show(on: nil)
            f.defaults.set(false, forKey: FileTrayConstants.enabledKey)
            try inactive()
        }
    }

    func testPreviewAndDirectoryCopyNeverUseClipboardOrAcceptDetachedActions() throws {
        try withPanel { f, panel, board in
            let directory = try f.folder("目标")
            try f.configure([directory])
            f.defaults.set(true, forKey: TrayPreviewDefaults.enabledKey)
            let table = panel.tray.table
            table.pasteboard = { XCTFail("暂存列表不在当前页面"); return board }
            XCTAssertTrue(panel.tray.store.add([try f.file()]))
            table.selectAll(nil)
            panel.sendEvent(try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: " ",
                charactersIgnoringModifiers: " ", isARepeat: false, keyCode: UInt16(kVK_Space))))
            XCTAssertTrue(panel.contentView is TrayPreviewView)
            _ = table.tryToPerform(#selector(NSText.copy(_:)), with: nil)
            panel.cancelOperation(nil)
            XCTAssertTrue(try panel.command("c", flags: [.command, .shift]))
            XCTAssertTrue(panel.contentView is TrayCopyView)
            _ = table.tryToPerform(#selector(NSText.paste(_:)), with: nil)
            XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
            panel.cancelOperation(nil)
            XCTAssertTrue(panel.firstResponder === table)
        }
    }

    func testSelectionFocusAndProtectionRecheckedAfterClipboardAccess() throws {
        try withPanel { f, panel, board in
            let table = panel.tray.table
            let a = try f.file("甲.txt"), b = try f.file("乙.txt"), c = try f.file("丙.txt")
            XCTAssertTrue(panel.tray.store.add([a, b]))
            table.selectAll(nil)
            XCTAssertTrue(board.writeObjects([c as NSURL]))
            let revision = board.changeCount
            table.pasteboard = { table.selectRowIndexes([1], byExtendingSelection: false); return board }
            XCTAssertTrue(try panel.command("c"))
            XCTAssertEqual(board.changeCount, revision)
            table.pasteboard = { [weak panel] in panel?.focused = false; return board }
            XCTAssertTrue(try panel.command("v"))
            XCTAssertEqual(panel.tray.store.items.map(\.url), [a, b])
            panel.focused = true
            table.pasteboard = { f.defaults.set(true, forKey: PreviewPrivacyKeys.presentation); return board }
            XCTAssertTrue(try panel.command("c"))
            XCTAssertEqual(board.changeCount, revision)
            XCTAssertEqual(FileDrop.urls(from: board), [c])
            table.pasteboard = { board }
        }
    }
}
