import AppKit
import XCTest
@testable import DockEcho

@MainActor
final class ShelfCopyPanelTests: XCTestCase {
    private func sample(_ f: TrayCopyFixture) throws -> ShelfCopyDrop {
        _ = NSApplication.shared
        let folder = try ShelfFolder(f.folder("长路径测试/年度项目/评审材料/交付"))
        XCTAssertTrue(ShelfFolders(enabled: true, folders: [folder], copyOnDrop: true)
            .save(replacing: ShelfFolders(), in: f.defaults))
        let files = try [f.file("海报.txt"), f.file("说明.txt")]
        return try XCTUnwrap(ShelfCopyDrop(urls: files, target: folder, displayKey: "sample", defaults: f.defaults))
    }

    func testFixedDestinationShowsPathAndCountWithoutATrayOrPicker() throws {
        let f = try TrayCopyFixture()
        let drop = try sample(f)
        let batch = TrayCopyBatch(defaults: f.defaults, drop: drop)
        let page = TrayCopyView(sources: drop.sources, defaults: f.defaults, batch: batch)
        let panel = NSPanel(contentRect: page.frame, styleMask: .titled, backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.contentView = page
        defer { panel.close() }
        let ui = LaunchGroupUI(window: panel)
        ui.settle()
        XCTAssertEqual(page.table.numberOfRows, 2)
        XCTAssertNil(page.table.toggle)
        let labels = ui.controls(NSTextField.self).map(\.stringValue)
        XCTAssertTrue(labels.contains { $0.contains("2 个文件") && $0.contains("交付") })
        XCTAssertTrue(labels.contains(drop.folder.url.path))
        XCTAssertTrue(ui.controls(NSButton.self).contains { $0.title == "只复制" && $0.isEnabled })
        XCTAssertTrue(batch.jobs.isEmpty)
    }
}

extension ShelfCopyPanelTests {
    func testCancelledAndInterruptedRequestsClearPathsAndDisarmRetainedActions() throws {
        for mode in ["cancel", "presentation", "disable", "remove", "pins", "source"] {
            let f = try TrayCopyFixture()
            let drop = try sample(f)
            var current = true
            let panel = ShelfCopyPanel(drop: drop, defaults: f.defaults) { current }
            defer { panel.close() }
            let ui = LaunchGroupUI(window: panel)
            ui.settle()
            let button = try XCTUnwrap(ui.controls(NSButton.self).first { $0.title == "只复制" })
            let path = try XCTUnwrap(ui.controls(NSTextField.self).first { $0.stringValue == drop.folder.url.path })
            let page = try XCTUnwrap(panel.contentView as? TrayCopyView)
            let confirm = try XCTUnwrap(button.action)
            var retired = 0
            panel.dismissed = { retired += 1 }
            switch mode {
            case "cancel": panel.cancelOperation(nil)
            case "presentation":
                f.defaults.set(true, forKey: PreviewPrivacyKeys.presentation)
                f.defaults.set(false, forKey: PreviewPrivacyKeys.presentation)
            case "disable", "remove":
                let old = try XCTUnwrap(ShelfFolders.load(f.defaults))
                var next = old
                if mode == "disable" { next.copyOnDrop = false } else { next.folders.removeAll() }
                XCTAssertTrue(next.save(replacing: old, in: f.defaults))
                XCTAssertTrue(old.save(replacing: next, in: f.defaults))
            case "pins": PinSetStore(defaults: f.defaults).setEnabled(true)
            default:
                current = false
                button.performClick(nil)
            }
            ui.settle()
            XCTAssertEqual(retired, 1, mode)
            XCTAssertEqual(page.table.numberOfRows, 0, mode)
            XCTAssertNil(button.action, mode)
            XCTAssertTrue(path.stringValue.isEmpty, mode)
            XCTAssertNil(path.toolTip, mode)
            NSApp.sendAction(confirm, to: page, from: button)
            ui.settle()
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: drop.folder.url.path), [], mode)
        }
    }

    func testNativeConfirmOnceReportsEachResultWithLongPathInBothSizes() throws {
        let f = try TrayCopyFixture()
        let drop = try sample(f)
        let dir = drop.folder.url
        let existing = dir.appendingPathComponent("说明.txt")
        try Data([42]).write(to: existing, options: .withoutOverwriting)
        let panel = ShelfCopyPanel(drop: drop, defaults: f.defaults) { true }
        defer { panel.close() }
        let ui = LaunchGroupUI(window: panel)
        let page = try XCTUnwrap(panel.contentView as? TrayCopyView)
        for compact in [true, false] {
            panel.appearance = NSAppearance(named: compact ? .darkAqua : .aqua)
            panel.setContentSize(compact ? FileTrayConstants.minimumSize : FileTrayConstants.initialSize)
            ui.settle()
            XCTAssertEqual(page.bounds.width, compact ? FileTrayConstants.minimumSize.width : FileTrayConstants.initialSize.width)
            let path = try XCTUnwrap(ui.controls(NSTextField.self).first { $0.stringValue == dir.path })
            XCTAssertTrue(page.bounds.contains(path.convert(path.bounds, to: page)))
            XCTAssertEqual(path.toolTip, dir.path)
            XCTAssertTrue(panel.makeFirstResponder(page.table))
            XCTAssertTrue(panel.firstResponder === page.table)
            try ui.captureCopy("shelf-drop-\(compact)")
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), ["说明.txt"])
        }
        let confirm = try XCTUnwrap(ui.controls(NSButton.self).first { $0.title == "只复制" })
        let action = try XCTUnwrap(confirm.action)
        NSApp.sendAction(action, to: page, from: confirm)
        NSApp.sendAction(action, to: page, from: confirm)
        ui.waitForCopy { ui.controls(NSButton.self).contains { $0.title == "完成" } }
        XCTAssertTrue(confirm.isHidden)
        let status = try (0..<2).map { try XCTUnwrap(page.table.view(atColumn: 0, row: $0, makeIfNecessary: true)?.toolTip) }
        XCTAssertTrue(status[0].hasSuffix("已复制"))
        XCTAssertTrue(status[1].hasSuffix("同名跳过"))
        XCTAssertEqual(try Data(contentsOf: existing), Data([42]))
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent("海报.txt")), Data([255, 0, 65]))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path).count, 2)
        try ui.click("完成")
        XCTAssertNil(confirm.action)
    }
}
