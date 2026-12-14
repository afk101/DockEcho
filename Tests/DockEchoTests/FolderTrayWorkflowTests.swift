import AppKit
import Carbon.HIToolbox
import XCTest
@testable import DockEcho

extension FolderPreviewTests {
    @MainActor private func trayButton(_ table: FolderPreviewTable, at row: Int) throws -> NSButton? {
        let cell = try XCTUnwrap(table.view(atColumn: 0, row: row, makeIfNecessary: true))
        cell.layoutSubtreeIfNeeded()
        return cell.subviews.compactMap { $0 as? NSButton }.first { $0.toolTip?.hasPrefix("加入暂存") == true }
    }

    @MainActor private func shows(_ panel: FolderPreviewPanel, _ status: String) -> Bool {
        panel.content.subviews.compactMap { $0 as? NSTextField }.contains { !$0.isHidden && $0.stringValue.hasPrefix(status) }
    }

    @MainActor func testFolderTrayFilteredClicksStayIndependentAndKeyboardAddsTheOtherOriginal() throws {
        let root = try makePreviewFolder(), folder = try newSubfolder("印厂", in: root)
        let name = "终校 24.png", first = root.appendingPathComponent(name), second = folder.appendingPathComponent(name)
        try sampleImage(first, red: true)
        try sampleImage(second, red: false)
        for number in 1...23 { try Data([UInt8(number)]).write(to: root.appendingPathComponent("终校 \(number).txt")) }
        let f = try TrayCopyFixture(), store = FileTrayStore()
        let tray = OffscreenTray(store: store, defaults: f.defaults)
        defer { tray.close() }
        let (controller, panel, _, _) = try openFolderBrowser(root, previews: true, filter: .fullName, tray: tray)
        defer { controller.hideNow() }
        let view = panel.content, table = view.table
        let prefs = f.defaults.persistentDomain(forName: f.suite) as NSDictionary?
        try focusFolderList(panel)
        try editFilter(panel, "终校")
        try leaveFilter(panel)
        try sendFileKey(panel, kVK_End)
        let frame = panel.frame, rect = table.visibleRect, row = table.selectedRow
        XCTAssertGreaterThan(rect.origin.y, 0)
        XCTAssertEqual(table.items[row], first)
        let button = try XCTUnwrap(trayButton(table, at: row))
        XCTAssertTrue(button.refusesFirstResponder)
        XCTAssertTrue(button.accessibilityLabel()?.contains(name) == true)
        XCTAssertTrue(button.sendAction(button.action, to: button.target))
        XCTAssertTrue(button.sendAction(button.action, to: button.target))
        let neighbor = try XCTUnwrap(trayButton(table, at: row - 1))
        XCTAssertTrue(neighbor.sendAction(neighbor.action, to: neighbor.target))
        untilFileState("Both clicks received") { store.items.count == 2 }
        XCTAssertEqual(store.dragURLs(at: [0, 1]), [first, table.items[row - 1]])
        XCTAssertEqual(table.visibleRect, rect)
        XCTAssertEqual(table.selectedRow, row)
        XCTAssertEqual(view.query, "终校")
        XCTAssertEqual(table.level?.location.url, root)
        XCTAssertEqual(panel.frame, frame)
        XCTAssertTrue(table.ownsKeyboard)
        try sendFileKey(panel, kVK_Space)
        untilFileState("Space still previews the selected original") { view.fileView.image.image != nil }
        try sendFileKey(panel, kVK_Space)
        try editFilter(panel, "印厂")
        try leaveFilter(panel)
        XCTAssertNil(try trayButton(table, at: 0))
        try sendFileKey(panel, kVK_RightArrow)
        untilFileState("Nested namesake") { table.items == [second] }
        try sendFileKey(panel, kVK_ANSI_T, flags: .control)
        untilFileState("Keyboard add") { store.items.count == 3 }
        XCTAssertEqual(store.dragURLs(at: [0, 2]), [first, second])
        XCTAssertEqual(f.defaults.persistentDomain(forName: f.suite) as NSDictionary?, prefs)
        XCTAssertEqual(tray.presentations, 0)
        tray.show(on: nil)
        XCTAssertEqual(tray.tray.table.numberOfRows, 3)
        for row in [0, 2] {
            let source = store.items[row], destination = try f.folder("收件 \(row)")
            XCTAssertEqual(try TrayCopyJob(source: source, folder: TrayCopyFolder(destination)).copy(), .copied)
            XCTAssertEqual(try Data(contentsOf: destination.appendingPathComponent(name)), try Data(contentsOf: source.url))
        }
    }

    @MainActor func testFolderTrayOnlyExplicitRelistingCanReplaceAnInvalidReference() throws {
        let root = try makePreviewFolder(), url = root.appendingPathComponent("资料.txt")
        try Data([1]).write(to: url)
        let f = try TrayCopyFixture(), store = FileTrayStore()
        let tray = OffscreenTray(store: store, defaults: f.defaults)
        defer { tray.close() }
        let (controller, panel, _, target) = try openFolderBrowser(root, browse: false, tray: tray)
        defer { controller.hideNow() }
        let table = panel.content.table
        XCTAssertNil(table.level?.entry(url))
        let old = try XCTUnwrap(trayButton(table, at: 0))
        old.performClick(nil)
        untilFileState("Initial reference") { store.items.count == 1 }
        let saved = store.items
        XCTAssertEqual(old.toolTip, "已暂存")
        XCTAssertTrue(old.accessibilityPerformPress())
        untilFileState("Duplicate reported") { self.shows(panel, "已暂存") }
        XCTAssertFalse(table.ownsKeyboard)
        try Data([2]).write(to: url, options: .atomic)
        old.performClick(nil)
        untilFileState("Stale identity") { self.shows(panel, "加入失败") }
        XCTAssertNil(store.dragURLs(at: [0]))
        controller.hideNow()
        XCTAssertFalse(old.accessibilityPerformPress())
        XCTAssertNil(old.accessibilityLabel())
        controller.hover(.folder(root, target))
        untilFileState("Same path listed again") { table.items == [url] }
        old.performClick(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.06))
        XCTAssertEqual(store.items, saved)
        let fresh = try XCTUnwrap(trayButton(table, at: 0))
        XCTAssertFalse(old === fresh)
        fresh.performClick(nil)
        untilFileState("Explicit re-add in place") { store.dragURLs(at: [0]) == [url] }
        XCTAssertEqual(store.items.count, 1)
        XCTAssertNotEqual(store.items, saved)
        XCTAssertEqual(try Data(contentsOf: url), Data([2]))
        store.clear()
        XCTAssertTrue(fresh.toolTip?.hasPrefix("加入暂存") == true)
    }

    @MainActor func testFolderTrayUnavailableNeverUpgradesAPathOnlyRow() throws {
        let f = try TrayCopyFixture(), file = try f.file("原件.txt")
        let root = file.deletingLastPathComponent()
        let tray = OffscreenTray(store: FileTrayStore(), defaults: f.defaults)
        defer { tray.close() }
        let (controller, panel, privacy, target) = try openFolderBrowser(root, browse: false, tray: tray)
        defer { controller.hideNow() }
        let table = panel.content.table
        let old = try XCTUnwrap(trayButton(table, at: 0))
        for key in [FolderPreviewDefaults.showTrayButton, FileTrayConstants.enabledKey] {
            f.defaults.set(false, forKey: key)
            controller.hover(.folder(root, target))
            untilFileState("Fallback listing for \(key)") { table.items == [file] }
            XCTAssertNil(table.level)
            XCTAssertNil(try trayButton(table, at: 0))
            XCTAssertNil(table.trayStore)
            XCTAssertFalse(old.accessibilityPerformPress())
            f.defaults.set(true, forKey: key)
            XCTAssertTrue(table.items.isEmpty)
        }
        f.defaults.set(false, forKey: FolderPreviewDefaults.enabled)
        XCTAssertFalse(f.defaults.folderTrayAvailable)
        privacy.presentationProtected = true
        controller.hover(.folder(root, target))
        privacy.presentationProtected = false
        XCTAssertTrue(table.items.isEmpty && tray.tray.store.items.isEmpty)
    }

    @MainActor func testFolderTrayRejectsLateResultsEvenIfTheSameRowIsVisibleAgain() throws {
        let root = try makePreviewFolder(), url = root.appendingPathComponent("合同.txt")
        try Data([1]).write(to: url)
        for change in ["保护", "暂存", "快览", "按钮", "筛选", "替换"] {
            let f = try TrayCopyFixture(), store = FileTrayStore()
            let tray = OffscreenTray(store: store, defaults: f.defaults)
            defer { tray.close() }
            let checked = expectation(description: change), release = DispatchSemaphore(value: 0)
            let (controller, panel, privacy, target) = try openFolderBrowser(root, filter: .fullName, tray: tray) { level, file in
                XCTAssertFalse(Thread.isMainThread)
                let original = level.verifiedTrayItem(file)
                XCTAssertNotNil(original)
                checked.fulfill()
                XCTAssertEqual(release.wait(timeout: .now() + 3), .success)
                return original
            }
            defer { controller.hideNow() }
            let table = panel.content.table, preferences = controller.preferences
            let old = try XCTUnwrap(trayButton(table, at: 0))
            old.performClick(nil)
            wait(for: [checked], timeout: 2)
            switch change {
            case "保护": privacy.presentationProtected = true; privacy.presentationProtected = false
            case "暂存":
                preferences.defaults.set(false, forKey: FileTrayConstants.enabledKey)
                preferences.defaults.set(true, forKey: FileTrayConstants.enabledKey)
            case "快览": preferences.enabled = false; preferences.enabled = true
            case "按钮":
                preferences.defaults.set(false, forKey: FolderPreviewDefaults.showTrayButton)
                preferences.defaults.set(true, forKey: FolderPreviewDefaults.showTrayButton)
            case "筛选":
                try focusFolderList(panel)
                try editFilter(panel, "不存在")
                XCTAssertTrue(table.items.isEmpty)
                old.performClick(nil)
                try leaveFilter(panel)
                try sendFileKey(panel, kVK_ANSI_T, flags: .control)
                try sendFileKey(panel, kVK_Escape)
            default: try Data([2]).write(to: url, options: .atomic)
            }
            if change != "筛选", change != "替换" {
                XCTAssertNil(table.level, change)
                XCTAssertTrue(table.items.isEmpty && panel.content.query.isEmpty)
                controller.hover(.folder(root, target))
                untilFileState("Fresh hover") { table.items == [url] }
                old.performClick(nil)
            }
            release.signal()
            RunLoop.main.run(until: Date().addingTimeInterval(0.09))
            XCTAssertTrue(store.items.isEmpty, change)
            XCTAssertFalse(shows(panel, "已加入"), change)
            XCTAssertEqual(shows(panel, "加入失败"), change == "替换", change)
        }
    }

    func testFolderTrayRejectsLegacyAliasesLinksAndChangedAncestorsIncludingAboveRoot() throws {
        let fm = FileManager.default
        for depth in 0...3 {
            let base = try makePreviewFolder(), outer = try newSubfolder("外层", in: base)
            let root = try newSubfolder("根", in: outer), group = try newSubfolder("子目录", in: root)
            let end = try newSubfolder("终稿", in: group), file = end.appendingPathComponent("展册.pdf")
            try samplePDF(file)
            XCTAssertNil(try readLevel(FolderLocation(root: end)).level?.verifiedTrayItem(file))
            let top = try XCTUnwrap(readLevel(FolderLocation(root: root, forTray: true)).level)
            let middle = try XCTUnwrap(readLevel(XCTUnwrap(top.child(group))).level)
            let level = try XCTUnwrap(readLevel(XCTUnwrap(middle.child(end))).level)
            let item = try XCTUnwrap(level.verifiedTrayItem(file))
            XCTAssertTrue(level.stillLists(item, at: file))
            let directory = [outer, root, group, end][depth]
            let old = base.appendingPathComponent("旧", isDirectory: true)
            try fm.moveItem(at: directory, to: old)
            try fm.createDirectory(at: directory, withIntermediateDirectories: false)
            for child in try fm.contentsOfDirectory(at: old, includingPropertiesForKeys: nil) {
                try fm.moveItem(at: child, to: directory.appendingPathComponent(child.lastPathComponent))
            }
            XCTAssertEqual(item, FileTrayItem(file))
            XCTAssertFalse(level.stillLists(item, at: file))
        }
        let root = try makePreviewFolder(), file = root.appendingPathComponent("a.txt")
        let link = root.appendingPathComponent("b"), alias = root.appendingPathComponent("c")
        try Data([1]).write(to: file)
        try fm.createSymbolicLink(at: link, withDestinationURL: file)
        try URL.writeBookmarkData(file.bookmarkData(options: .suitableForBookmarkFile), to: alias)
        let level = try XCTUnwrap(readLevel(FolderLocation(root: root, forTray: true)).level)
        XCTAssertNil(level.trayEntry(link))
        XCTAssertNil(level.trayEntry(alias))
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        XCTAssertNil(level.verifiedTrayItem(file))
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        let moved = root.appendingPathComponent("moved.txt")
        try fm.moveItem(at: file, to: moved)
        XCTAssertNil(level.verifiedTrayItem(file))
        try fm.createSymbolicLink(at: file, withDestinationURL: moved)
        XCTAssertNil(level.verifiedTrayItem(file))
    }
}
