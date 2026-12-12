import AppKit
import XCTest
@testable import DockEcho

@MainActor final class TrayCopyPanelTests: XCTestCase {
    func testCopyActionOnlyAppearsWhenEnabled() throws {
        _ = NSApplication.shared
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: FileTrayConstants.enabledKey)
        let panel = OffscreenTray(store: FileTrayStore(), defaults: defaults)
        defer { panel.close() }
        let ui = LaunchGroupUI(window: panel)
        let visible = { ui.controls(NSButton.self).contains { $0.title == "复制到…" && !$0.isHiddenOrHasHiddenAncestor } }
        XCTAssertFalse(visible())
        defaults.set(true, forKey: "fileTrayCopyEnabled")
        panel.show(on: nil)
        ui.settle()
        XCTAssertTrue(visible())
        defaults.set(false, forKey: "fileTrayCopyEnabled")
        ui.settle()
        XCTAssertFalse(visible())
    }
}

extension TrayCopyPanelTests {
    private func sample(_ f: TrayCopyFixture, publish: @escaping TrayCopyJob.Publish = TrayCopyJob.publish)
        throws -> (OffscreenTray, LaunchGroupUI, [URL], [URL]) {
        _ = NSApplication.shared
        let sources = try [f.file("发布说明.pdf", in: "春季项目/审校/定稿", bytes: Data([1, 2, 0, 4])),
                           f.file("排期表.csv", in: "春季项目/策划/计划", bytes: Data("档期,日期\n春季,3月21日".utf8))]
        let folders = try [f.folder("春季项目/设计组/交付"), f.folder("春季项目/文案组/交付")]
        try f.configure(folders)
        let store = FileTrayStore()
        let panel = OffscreenTray(store: store, defaults: f.defaults, publish: publish)
        let ui = LaunchGroupUI(window: panel)
        panel.show(on: nil)
        let drag = FileDrag()
        defer { drag.draggingPasteboard.releaseGlobally() }
        drag.draggingSourceOperationMask = .copy
        XCTAssertTrue(drag.draggingPasteboard.writeObjects(sources as [NSURL]))
        XCTAssertTrue(panel.tray.performDragOperation(drag))
        panel.tray.table.selectRowIndexes([0, 1], byExtendingSelection: false)
        ui.settle()
        return (panel, ui, sources, folders)
    }

    private func checkFolders(_ panel: FileTray, _ ui: LaunchGroupUI) throws -> TrayCopyView {
        try ui.click("复制到…")
        let review = try XCTUnwrap(panel.contentView as? TrayCopyView)
        XCTAssertTrue(panel.firstResponder === review.table)
        XCTAssertEqual(review.table.numberOfRows, 6)
        let submit = try XCTUnwrap(ui.controls(NSButton.self).first { $0.title == "确认复制" })
        XCTAssertFalse(submit.isEnabled)
        for row in [4, 5] {
            review.table.scrollRowToVisible(row)
            ui.settle()
            let cell = try XCTUnwrap(review.table.view(atColumn: 0, row: row, makeIfNecessary: true))
            let check = try XCTUnwrap(ui.controls(NSButton.self).first { $0.isDescendant(of: cell) })
            XCTAssertEqual(check.state, .off)
            check.performClick(nil)
            XCTAssertEqual(check.state, .on)
        }
        ui.settle()
        XCTAssertTrue(submit.isEnabled)
        return review
    }

    private func checkBytes(_ sources: [URL], _ folders: [URL], original: [Data], preserved: URL? = nil) throws {
        XCTAssertEqual(try sources.map { try Data(contentsOf: $0) }, original)
        for dir in folders {
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted(),
                           sources.map(\.lastPathComponent).sorted())
            for (index, source) in sources.enumerated() {
                let output = dir.appendingPathComponent(source.lastPathComponent)
                XCTAssertEqual(try Data(contentsOf: output), output == preserved ? Data("已交付".utf8) : original[index])
            }
        }
    }

    func testNativeDropCheckAndConfirmTwoByTwoPreservesSelectionThenExportsWithFeatureOff() throws {
        let f = try TrayCopyFixture()
        let (panel, ui, sources, folders) = try sample(f)
        defer { panel.close() }
        let original = try sources.map { try Data(contentsOf: $0) }
        let saved = panel.tray.store.items
        panel.appearance = NSAppearance(named: .aqua)
        try ui.captureCopy("tray-light")
        let prefs = f.defaults.persistentDomain(forName: f.suite) as NSDictionary?
        let review = try checkFolders(panel, ui)
        for dir in folders { XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), []) }
        panel.appearance = NSAppearance(named: .aqua)
        panel.setContentSize(FileTrayConstants.initialSize)
        review.table.scrollRowToVisible(0)
        try ui.captureCopy("confirm-light")
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.setContentSize(FileTrayConstants.minimumSize)
        review.table.scrollRowToVisible(5)
        try ui.captureCopy("confirm-compact")
        for dir in folders { XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), []) }
        try ui.click("确认复制")
        ui.waitForCopy { ui.controls(NSButton.self).contains { $0.title == "返回暂存" } }
        XCTAssertEqual(review.table.numberOfRows, 4)
        for i in 0..<4 {
            let row = try XCTUnwrap(review.table.view(atColumn: 0, row: i, makeIfNecessary: true))
            XCTAssertTrue(row.toolTip?.hasSuffix("\n已复制") == true)
        }
        try checkBytes(sources, folders, original: original)
        XCTAssertEqual(panel.tray.store.items, saved)
        XCTAssertEqual(f.defaults.persistentDomain(forName: f.suite) as NSDictionary?, prefs)
        try ui.click("返回暂存")
        XCTAssertTrue(panel.firstResponder === panel.tray.table)
        XCTAssertEqual(panel.tray.table.selectedRowIndexes, [0, 1])
        f.defaults.set(false, forKey: TrayCopyDefaults.enabledKey)
        ui.settle()
        XCTAssertTrue(panel.tray.copyButton.isHidden)
        let table = panel.tray.table
        XCTAssertTrue(table.canDragRows(with: [0, 1], at: .zero))
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        XCTAssertTrue(board.writeObjects(try [0, 1].map {
            try XCTUnwrap(panel.tray.tableView(table, pasteboardWriterForRow: $0))
        }))
        XCTAssertEqual(FileDrop.urls(from: board)?.map(\.path), sources.map(\.path))
        XCTAssertEqual(panel.tray.store.items, saved)
        try checkBytes(sources, folders, original: original)
    }

    func testKeyboardAndOnePreexistingNameLeaveThreeSuccessfulCopies() throws {
        let f = try TrayCopyFixture()
        let (panel, ui, sources, folders) = try sample(f)
        defer { panel.close() }
        let preserved = folders[0].appendingPathComponent(sources[0].lastPathComponent)
        try Data("已交付".utf8).write(to: preserved, options: .withoutOverwriting)
        let original = try sources.map { try Data(contentsOf: $0) }
        let saved = panel.tray.store.items
        func key(_ text: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                windowNumber: panel.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text,
                isARepeat: false, keyCode: code))
        }
        XCTAssertTrue(panel.tray.copyButton.performKeyEquivalent(with: try key("c", 8, [.command, .shift])))
        ui.settle()
        let review = try XCTUnwrap(panel.contentView as? TrayCopyView)
        panel.sendEvent(try key(" ", 49))
        XCTAssertEqual(review.table.selectedRow, 4)
        panel.sendEvent(try key(String(try XCTUnwrap(UnicodeScalar(NSDownArrowFunctionKey))), 125, [.function, .numericPad]))
        XCTAssertEqual(review.table.selectedRow, 5)
        panel.sendEvent(try key(" ", 49))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folders[0].path).count, 1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folders[1].path), [])
        let submit = try XCTUnwrap(ui.controls(NSButton.self).first { $0.title == "确认复制" })
        XCTAssertTrue(submit.performKeyEquivalent(with: try key("\r", 36)))
        XCTAssertFalse(submit.isEnabled)
        ui.waitForCopy { ui.controls(NSButton.self).contains { $0.title == "返回暂存" } }
        let statuses = try (0..<4).map { i -> String in
            let row = try XCTUnwrap(review.table.view(atColumn: 0, row: i, makeIfNecessary: true))
            return try XCTUnwrap(row.toolTip?.components(separatedBy: "\n").last)
        }
        XCTAssertEqual(statuses, ["同名跳过", "已复制", "已复制", "已复制"])
        try checkBytes(sources, folders, original: original, preserved: preserved)
        XCTAssertEqual(panel.tray.store.items, saved)
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.setContentSize(FileTrayConstants.initialSize)
        review.table.scrollRowToVisible(0)
        try ui.captureCopy("results-dark")
        panel.cancelOperation(nil)
        XCTAssertTrue(panel.contentView === panel.tray)
        XCTAssertTrue(panel.firstResponder === panel.tray.table)
    }

    func testCancelAndImmediatePresentationDismissalDuringOneOperation() throws {
        for protect in [false, true] {
            let f = try TrayCopyFixture()
            let gate = DispatchSemaphore(value: 0)
            let entered = expectation(description: "first OS operation only")
            let (panel, ui, sources, folders) = try sample(f) { file, directory, name in
                entered.fulfill()
                XCTAssertFalse(Thread.isMainThread)
                XCTAssertEqual(gate.wait(timeout: .now() + 5), .success)
                return try TrayCopyJob.publish(file, directory, name)
            }
            defer { panel.close() }
            let saved = panel.tray.store.items
            let review = try checkFolders(panel, ui)
            let action = try XCTUnwrap(ui.controls(NSButton.self).first { $0.title == "确认复制" })
            action.performClick(nil)
            wait(for: [entered], timeout: 3)
            action.performClick(nil)
            XCTAssertFalse(action.isEnabled)
            if protect {
                let retained = try XCTUnwrap(review.table.view(atColumn: 0, row: 0, makeIfNecessary: true) as? NSTableCellView)
                XCTAssertNotNil(retained.toolTip)
                f.defaults.set(true, forKey: PreviewPrivacyKeys.presentation)
                XCTAssertNil(retained.toolTip)
                XCTAssertEqual(retained.textField?.stringValue, "")
                XCTAssertTrue(review.isHidden)
                XCTAssertNil(review.window)
                XCTAssertEqual(review.table.numberOfRows, 0)
                XCTAssertTrue(panel.tray.isHidden)
                XCTAssertEqual(panel.tray.table.numberOfRows, 0)
                f.defaults.set(false, forKey: PreviewPrivacyKeys.presentation)
                XCTAssertTrue(panel.tray.isHidden)
            } else {
                try ui.click("取消余项")
            }
            gate.signal()
            if protect {
                ui.waitForCopy { !panel.tray.waitingForCopy }
                XCTAssertTrue(panel.tray.isHidden && panel.contentView === panel.tray)
                XCTAssertEqual(review.table.numberOfRows, 0)
                XCTAssertFalse(ui.controls(NSButton.self).contains { $0.title == "返回暂存" })
                panel.show(on: nil)
                XCTAssertEqual(panel.tray.table.numberOfRows, 2)
                XCTAssertNil(review.window)
            } else {
                ui.waitForCopy { ui.controls(NSButton.self).contains { $0.title == "返回暂存" } }
                for i in 0..<4 {
                    let row = try XCTUnwrap(review.table.view(atColumn: 0, row: i, makeIfNecessary: true))
                    XCTAssertTrue(row.toolTip?.hasSuffix(i == 0 ? "\n已复制" : "\n已取消") == true)
                }
            }
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folders[0].path), [sources[0].lastPathComponent])
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folders[1].path), [])
            XCTAssertEqual(panel.tray.store.items, saved)
        }
    }

    func testEscapeFromReviewReturnsWithoutStarting() throws {
        let f = try TrayCopyFixture()
        let (panel, ui, _, folders) = try sample(f)
        defer { panel.close() }
        let review = try checkFolders(panel, ui)
        panel.sendEvent(try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: "\u{1b}",
            charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)))
        ui.settle()
        XCTAssertNil(review.window)
        XCTAssertTrue(panel.firstResponder === panel.tray.table)
        XCTAssertEqual(panel.tray.table.selectedRowIndexes, [0, 1])
        for dir in folders { XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), []) }
    }
}
