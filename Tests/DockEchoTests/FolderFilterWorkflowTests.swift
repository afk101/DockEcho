import AppKit
import Carbon.HIToolbox
import XCTest
@testable import DockEcho

extension FolderPreviewTests {
    @MainActor func testFilterSingleLevelDoesNotRescanOrEnterAndCancelsOnPrivacyOrRootSwitch() throws {
        let base = try makePreviewFolder(), root = try newSubfolder("快览", in: base)
        let child = try newSubfolder("资料", in: root)
        let targetFile = root.appendingPathComponent("校样 2000.txt")
        try Data().write(to: child.appendingPathComponent("子级独有.txt"))
        try Data().write(to: root.appendingPathComponent(".隐藏.txt"))
        for i in 1...2_000 { try Data().write(to: root.appendingPathComponent("校样 \(i).txt")) }
        let lock = NSLock()
        var reads = [URL]()
        let (controller, panel, privacy, target) = try openFolderBrowser(root, read: { location, sort, hidden, preview in
            lock.withLock { reads.append(location.url) }
            XCTAssertFalse(Thread.isMainThread)
            return try location.read(sortedBy: sort, showHidden: hidden, previewFiles: preview)
        }, filter: .fullName, browse: false)
        defer { controller.hideNow() }
        let view = panel.content, table = view.table, frame = panel.frame
        let field = try XCTUnwrap(view.subviews.compactMap { $0 as? NSSearchField }.first)
        let original = table.items
        XCTAssertEqual(original.count, 2_001)
        XCTAssertNil(table.level?.child(child))
        XCTAssertFalse(table.ownsKeyboard || panel.isKeyWindow)
        let before = controller.preferences.defaults.dictionaryRepresentation() as NSDictionary
        try focusFolderList(panel)
        let marker = try XCTUnwrap(view.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue.contains("项 ·") })
        for word in ["子级独有", "隐藏"] {
            try editFilter(panel, word)
            untilFileState("没有带入子层或隐藏项") { marker.stringValue.hasPrefix("0/") && table.items.isEmpty }
        }
        for word in ["校样", "txt", "校样 2", "20", "txt 2000"] {
            try editFilter(panel, word)
            XCTAssertTrue(table.items.isEmpty)
        }
        try leaveFilter(panel)
        untilFileState("只取最后一词组") { table.items == [targetFile] && table.selectedRow == 0 }
        XCTAssertTrue(marker.stringValue.hasPrefix("1/\(2_001.formatted()) 项"))
        controller.hover(.folder(root, target))
        XCTAssertEqual(panel.frame, frame)
        try sendFileKey(panel, kVK_Escape)
        XCTAssertEqual(table.items, original)
        try editFilter(panel, "资料")
        untilFileState("只剩目录") { table.items == [child] }
        try leaveFilter(panel)
        try sendFileKey(panel, kVK_RightArrow)
        XCTAssertEqual(table.items, [child])
        XCTAssertEqual(lock.withLock { reads }, [root])
        XCTAssertEqual(before, controller.preferences.defaults.dictionaryRepresentation() as NSDictionary)
        try editFilter(panel, "txt")
        controller.hover(.folder(child, target))
        untilFileState("换根") { table.level?.location.url == child }
        XCTAssertEqual(view.query, "")
        XCTAssertEqual(field.stringValue, "")
        XCTAssertEqual(table.items.map(\.lastPathComponent), ["子级独有.txt"])
        XCTAssertFalse(table.ownsKeyboard)
        controller.hover(.folder(root, target))
        untilFileState("回到起始目录") { table.items.count == 2_001 }
        try focusFolderList(panel)
        try editFilter(panel, "校样")
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        privacy.presentationProtected = true
        privacy.presentationProtected = false
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertTrue(view.query.isEmpty && table.items.isEmpty && field.isHidden && field.stringValue.isEmpty)
        XCTAssertNil(field.currentEditor())
        XCTAssertEqual(editor.string, "")
        XCTAssertEqual(lock.withLock { reads }, [root, child, root])
    }

    @MainActor func testFilterHiddenEmptyFailureAndReplacedDirectoryAreDistinct() throws {
        let root = try makePreviewFolder()
        let hidden = root.appendingPathComponent(".计划.json")
        try Data("1".utf8).write(to: hidden)
        let (controller, panel, _, target) = try openFolderBrowser(root, filter: .stem, browse: false)
        defer { controller.hideNow() }
        let view = panel.content, table = view.table
        func message(_ text: String) -> Bool {
            view.subviews.compactMap { $0 as? NSTextField }.contains { !$0.isHidden && $0.stringValue == text }
        }
        XCTAssertTrue(message("没有可显示的项目"))
        try focusFolderList(panel)
        try editFilter(panel, "计划")
        XCTAssertTrue(message("没有可显示的项目"))
        controller.preferences.showHidden = true
        XCTAssertTrue(view.query.isEmpty)
        controller.hover(.folder(root, target))
        untilFileState("显示隐藏项") { table.items == [hidden] }
        try focusFolderList(panel)
        try editFilter(panel, "json")
        XCTAssertTrue(message("没有匹配的项目"))
        try editFilter(panel, "计划")
        XCTAssertEqual(table.items, [hidden])
        try leaveFilter(panel)
        try Data("2".utf8).write(to: hidden, options: .atomic)
        try sendFileKey(panel, kVK_Return, flags: .command)
        untilFileState("同名替换不可定位") { table.level == nil && table.items.isEmpty && view.query.isEmpty }
        let child = try newSubfolder("子文件夹", in: root)
        try Data().write(to: child.appendingPathComponent("资料.txt"))
        controller.hover(.folder(child, target))
        untilFileState("已绑定子目录") { table.items.count == 1 }
        try focusFolderList(panel)
        try editFilter(panel, "资料")
        try FileManager.default.moveItem(at: child, to: root.appendingPathComponent("旧目录"))
        _ = try newSubfolder("子文件夹", in: root)
        untilFileState("目录身份失效") { table.level == nil && view.query.isEmpty && table.items.isEmpty }
        controller.hover(.folder(root.appendingPathComponent("已移走", isDirectory: true), target))
        untilFileState("无法读取不是无匹配") { message("无法读取此文件夹") }
        XCTAssertTrue(try XCTUnwrap(view.subviews.compactMap { $0 as? NSSearchField }.first).isHidden)
    }

    @MainActor func testFilterTwoLevelsRestoreTermsIdentityPositionAndEscapeAfterPDF() throws {
        let root = try makePreviewFolder(), parent = try newSubfolder("Z 春季 送印", in: root)
        let child = try newSubfolder("Z 印厂 校对", in: parent)
        let pdf = child.appendingPathComponent("春季 校样 v12.pdf")
        try samplePDF(pdf)
        try Data().write(to: child.appendingPathComponent("春季 校样 v11.pdf"))
        let query = ["送印 春季", "印厂 校对"]
        for (i, folder) in [root, parent].enumerated() {
            for number in 1...20 { try Data().write(to: folder.appendingPathComponent("A \(query[i]) \(number).txt")) }
            try Data().write(to: folder.appendingPathComponent("B 不在结果中.txt"))
        }
        let (controller, panel, _, _) = try openFolderBrowser(root, previews: true, compact: true, filter: .fullName)
        defer { controller.hideNow() }
        let view = panel.content, table = view.table, frame = panel.frame
        try focusFolderList(panel)
        var positions: [NSRect] = []
        for (i, destination) in [parent, child].enumerated() {
            try editFilter(panel, query[i])
            try leaveFilter(panel)
            try sendFileKey(panel, kVK_End)
            XCTAssertEqual(table.items.count, 21)
            XCTAssertEqual(table.items.last, destination)
            positions.append(table.visibleRect)
            XCTAssertGreaterThan(table.visibleRect.minY, 0)
            try sendFileKey(panel, kVK_RightArrow)
            untilFileState("进入新层并清空") { table.level?.location.url == destination && view.query.isEmpty }
        }
        try editFilter(panel, "v12 校样 pdf")
        try leaveFilter(panel)
        XCTAssertEqual(table.items, [pdf])
        try sendFileKey(panel, kVK_Space)
        untilFileState("筛后预览指定 PDF") { view.fileView.title.stringValue == pdf.lastPathComponent && view.fileView.image.image != nil }
        XCTAssertFalse(panel.performKeyEquivalent(with: try filterKey(panel, kVK_ANSI_F, "f", flags: .command)))
        try sendFileKey(panel, kVK_Escape)
        XCTAssertFalse(view.isPreviewing)
        XCTAssertEqual(view.query, "v12 校样 pdf")
        XCTAssertEqual(table.items, [pdf])
        XCTAssertEqual(panel.frame, frame)
        try sendFileKey(panel, kVK_Escape)
        XCTAssertTrue(view.query.isEmpty)
        XCTAssertEqual(table.items.count, 2)
        for i in [1, 0] {
            try sendFileKey(panel, kVK_LeftArrow)
            untilFileState("恢复第 \(i) 层") { view.query == query[i] && table.items.count == 21 }
            XCTAssertEqual(table.selectedRow, 20)
            XCTAssertEqual(table.items.last, i == 1 ? child : parent)
            XCTAssertEqual(table.visibleRect, positions[i])
        }
        try sendFileKey(panel, kVK_RightArrow)
        untilFileState("再次进入") { table.level?.location.url == parent }
        try FileManager.default.moveItem(at: parent, to: root.appendingPathComponent("旧目录"))
        _ = try newSubfolder(parent.lastPathComponent, in: root)
        try sendFileKey(panel, kVK_LeftArrow)
        untilFileState("不把选区给同名替身") { view.query == query[0] }
        XCTAssertEqual(table.selectedRow, -1)
        try sendFileKey(panel, kVK_Escape)
        XCTAssertEqual(table.items.count, 23)
        try sendFileKey(panel, kVK_Escape)
        XCTAssertTrue(table.items.isEmpty && view.query.isEmpty && !table.ownsKeyboard)
    }
}

extension FolderPreviewTests {
    @MainActor func testFilterOpenRevealAndDragOnlyTheMatchingOriginal() throws {
        let base = try makePreviewFolder(), root = try newSubfolder("资料", in: base)
        let name = "终校 v12 #1.pdf", targetFile = root.appendingPathComponent(name)
        let neighbor = root.appendingPathComponent("终校 v11 #1.pdf")
        try samplePDF(targetFile)
        let bytes = try Data(contentsOf: targetFile)
        try Data("另一版本".utf8).write(to: neighbor)
        try Data("另一个目录".utf8).write(to: base.appendingPathComponent(name))
        var actions = [FolderCommand]()
        let (controller, panel, _, target) = try openFolderBrowser(root, perform: { command, url in
            XCTAssertEqual(url, targetFile)
            actions.append(command)
            return true
        }, filter: .fullName, browse: false)
        defer { controller.hideNow() }
        let table = panel.content.table
        func select() throws {
            controller.hover(.folder(root, target))
            untilFileState("原有两项") { table.items == [neighbor, targetFile] }
            try focusFolderList(panel)
            try editFilter(panel, "12 pdf 终校")
            try leaveFilter(panel)
            XCTAssertEqual(table.items, [targetFile])
            XCTAssertEqual(table.selectedRow, 0)
        }
        for flags in [NSEvent.ModifierFlags(), .command] {
            try select()
            try sendFileKey(panel, kVK_Return, flags: flags)
            untilFileState("交接后收起") { table.level == nil && panel.content.query.isEmpty }
        }
        XCTAssertEqual(actions, [.open, .reveal])
        try select()
        let cell = try XCTUnwrap(table.view(atColumn: 0, row: 0, makeIfNecessary: true))
        cell.layoutSubtreeIfNeeded()
        let point = cell.convert(NSPoint(x: cell.bounds.midX, y: cell.bounds.midY), to: nil)
        func mouse(_ kind: NSEvent.EventType, _ dx: CGFloat) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: kind, location: NSPoint(x: point.x + dx, y: point.y),
                modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                eventNumber: 1, clickCount: 1, pressure: 1))
        }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let dragged = expectation(description: "隔离拖放接收端")
        table.startDrag = { item, _, source in
            XCTAssertEqual(source.operation, .copy)
            guard let reference = item.item as? NSPasteboardItem else { return XCTFail("缺少原件") }
            XCTAssertEqual(reference.types, [.fileURL])
            XCTAssertTrue(board.writeObjects([reference]))
            source.onEnd?()
            dragged.fulfill()
        }
        table.mouseDown(with: try mouse(.leftMouseDown, 0))
        table.mouseDragged(with: try mouse(.leftMouseDragged, 12))
        wait(for: [dragged], timeout: 2)
        let urls = try XCTUnwrap(board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])
        XCTAssertEqual(urls, [targetFile])
        let destination = base.appendingPathComponent("接收端.pdf")
        try FileManager.default.copyItem(at: try XCTUnwrap(urls.first), to: destination)
        XCTAssertEqual(try Data(contentsOf: destination), bytes)
        XCTAssertEqual(try Data(contentsOf: targetFile), bytes)
        XCTAssertEqual(try Data(contentsOf: neighbor), Data("另一版本".utf8))
        XCTAssertTrue(table.items.isEmpty && panel.content.query.isEmpty)
    }
}
