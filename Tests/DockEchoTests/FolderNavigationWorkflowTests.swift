import AppKit
import Carbon.HIToolbox
import XCTest
@testable import DockEcho

extension FolderPreviewTests {
    @MainActor private func press(_ key: Int, in panel: FolderPreviewPanel) throws {
        let text = key == kVK_Space ? " " : ""
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: panel.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text,
            isARepeat: false, keyCode: UInt16(key)))
        XCTAssertTrue(panel.content.table.ownsKeyboard)
        panel.sendEvent(event)
    }

    @MainActor func testNavigationThreeRealLevelsKeyboardRestoresBothPositionsAndPDFOwnsArrows() throws {
        let base = try makePreviewFolder()
        let root = try newSubfolder("春季特刊", in: base)
        let parent = try newSubfolder("Z · 送印稿", in: root)
        let child = try newSubfolder("Z · 终审回稿（设计、编辑与印厂联合校样）", in: parent)
        for directory in [root, parent] {
            for i in 1...24 {
                try Data([UInt8(i)]).write(to: directory.appendingPathComponent("A · 版面 \(i).txt"))
            }
        }
        let image = child.appendingPathComponent("A · 封面.png")
        let pdf = child.appendingPathComponent("B · 彩页.pdf")
        try sampleImage(image, red: true)
        try samplePDF(pdf)
        let directories = [root, parent, child]
        let originals = try folderFingerprint(directories)
        for compact in [false, true] {
            let (controller, panel, privacy, target) = try openFolderBrowser(root, previews: true, compact: compact)
            defer { controller.hideNow() }
            let view = panel.content, table = view.table, file = view.fileView
            XCTAssertFalse(table.ownsKeyboard || panel.isVisible || panel.isKeyWindow)
            try focusFolderList(panel)
            try press(kVK_End, in: panel)
            XCTAssertEqual(table.items[table.selectedRow], parent)
            let rootRect = table.visibleRect
            XCTAssertGreaterThan(rootRect.minY, 0)
            try press(kVK_RightArrow, in: panel)
            untilFileState("first child") { table.level?.location.url == parent }
            XCTAssertEqual(table.selectedRow, 0)
            XCTAssertEqual(table.visibleRect.minY, 0)
            try press(kVK_End, in: panel)
            XCTAssertEqual(table.items[table.selectedRow], child)
            let parentRect = table.visibleRect
            XCTAssertGreaterThan(parentRect.minY, 0)
            try press(kVK_RightArrow, in: panel)
            untilFileState("second child") { table.items == [image, pdf] }
            XCTAssertEqual(table.selectedRow, 0)
            XCTAssertTrue(target.screen.visibleFrame.contains(panel.frame))
            try press(kVK_Space, in: panel)
            untilFileState("image") { file.title.stringValue == image.lastPathComponent && file.image.image != nil }
            try press(kVK_DownArrow, in: panel)
            untilFileState("PDF") { file.title.stringValue == pdf.lastPathComponent && file.image.image != nil }
            try press(kVK_RightArrow, in: panel)
            untilFileState("PDF page two") { file.image.accessibilityLabel()?.contains("第 2 页") == true }
            try press(kVK_LeftArrow, in: panel)
            untilFileState("PDF page one") { file.image.accessibilityLabel()?.contains("第 1 页") == true }
            try press(kVK_LeftArrow, in: panel)
            XCTAssertTrue(view.isPreviewing)
            XCTAssertEqual(table.level?.location.url, child)
            try press(kVK_Space, in: panel)
            XCTAssertTrue(file.isHidden)
            XCTAssertEqual(table.selectedRow, 1)
            try press(kVK_LeftArrow, in: panel)
            untilFileState("parent") { table.level?.location.url == parent }
            XCTAssertEqual(table.visibleRect, parentRect)
            XCTAssertEqual(table.items[table.selectedRow], child)
            try press(kVK_LeftArrow, in: panel)
            untilFileState("root") { table.level?.location.url == root }
            XCTAssertEqual(table.visibleRect, rootRect)
            XCTAssertEqual(table.items[table.selectedRow], parent)
            try press(kVK_LeftArrow, in: panel)
            XCTAssertEqual(table.level?.location.url, root)
            privacy.presentationProtected = true
            XCTAssertTrue(table.items.isEmpty)
            XCTAssertNil(table.level)
            XCTAssertFalse(table.ownsKeyboard || panel.isVisible || panel.isKeyWindow)
            XCTAssertEqual(try folderFingerprint(directories), originals)
        }
    }

    @MainActor func testNavigationNestedFileOpenRevealAndCopyOnlyDragUseExactChild() throws {
        let root = try makePreviewFolder()
        let child = try newSubfolder("A", in: root)
        let name = "档案 #7.txt"
        let file = child.appendingPathComponent(name)
        try Data([1]).write(to: file)
        try Data([2]).write(to: root.appendingPathComponent(name))
        let originals = try folderFingerprint([root, child])
        var actions: [FolderCommand] = []
        let (controller, panel, _, target) = try openFolderBrowser(root, perform: { command, url in
            XCTAssertEqual(url, file)
            actions.append(command)
            return true
        })
        defer { controller.hideNow() }
        let table = panel.content.table
        func enter() throws {
            controller.hover(.folder(root, target))
            untilFileState("loaded root") { table.level?.location.url == root }
            try focusFolderList(panel)
            let index = try XCTUnwrap(table.items.firstIndex(of: child))
            for _ in 0..<index { try press(kVK_DownArrow, in: panel) }
            XCTAssertEqual(table.items[table.selectedRow], child)
            try press(kVK_RightArrow, in: panel)
            untilFileState("loaded child") { table.items == [file] }
        }
        for flags in [NSEvent.ModifierFlags(), .command] {
            try enter()
            try sendFileKey(panel, kVK_Return, flags: flags)
            untilFileState("command dismissed panel") { table.items.isEmpty }
        }
        XCTAssertEqual(actions, [.open, .reveal])
        try enter()
        panel.content.layoutSubtreeIfNeeded()
        let cell = try XCTUnwrap(table.view(atColumn: 0, row: 0, makeIfNecessary: true) as? NSTableCellView)
        cell.layoutSubtreeIfNeeded()
        let origin = cell.convert(NSPoint(x: cell.bounds.midX, y: cell.bounds.midY), to: nil)
        func event(_ kind: NSEvent.EventType, _ offset: CGFloat) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: kind, location: NSPoint(x: origin.x + offset, y: origin.y),
                modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                eventNumber: 1, clickCount: 1, pressure: 1))
        }
        let delivered = expectation(description: "isolated drag receiver")
        table.startDrag = { item, _, source in
            XCTAssertEqual(source.operation, .copy)
            let paste = item.item as? NSPasteboardItem
            XCTAssertEqual(paste?.types, [.fileURL])
            XCTAssertEqual(paste?.string(forType: .fileURL), file.absoluteString)
            delivered.fulfill()
            source.onEnd?()
        }
        table.mouseDown(with: try event(.leftMouseDown, 0))
        table.mouseDragged(with: try event(.leftMouseDragged, 12))
        wait(for: [delivered], timeout: 2)
        XCTAssertTrue(table.items.isEmpty)
        XCTAssertEqual(actions, [.open, .reveal])
        XCTAssertEqual(try folderFingerprint([root, child]), originals)
    }

    /// Read only the owned fixtures, comparing names, object IDs, modification and change
    /// timestamps and bytes. Access time is intentionally not an edit.
    private func folderFingerprint(_ directories: [URL]) throws -> [URL: Data] {
        var result: [URL: Data] = [:]
        for dir in directories {
            let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            for url in [dir] + files {
                var info = stat()
                XCTAssertEqual(lstat(url.path, &info), 0)
                let stamp = [info.st_mtimespec, info.st_ctimespec].map { "\($0.tv_sec).\($0.tv_nsec)" }
                var bytes = Data("\(info.st_ino) \(stamp)".utf8)
                if info.st_mode & S_IFMT == S_IFREG { bytes.append(try Data(contentsOf: url)) }
                result[url] = bytes
            }
        }
        return result
    }
}
