import AppKit
import Carbon.HIToolbox
import XCTest
@testable import DockEcho

@MainActor
final class ProjectQuickPickPanelTests: XCTestCase {
    private let paths = [
        "/Users/Shared/方案/春季/海岸线",
        "/Users/Shared/方案/秋季/海岸线",
        "/Users/Shared/国际交付/交互设计/归档/设计评审/第二轮/👩🏽‍💻 Migration-存储改造与多语种验收.code-workspace",
        "/Users/Shared/迭代/Đặng Thị Ngọc Hân",
        "/Users/Shared/原型/J",
        "/Users/Shared/Apps/Canvas.xcodeproj"
    ]

    private func panel(width: CGFloat = 572, nameOnly: Bool = false, empty: Bool = false,
                       open: @escaping (String) -> Void = { _ in XCTFail("Unexpected open") }) throws -> ProjectQuickPickPanel {
        _ = NSApplication.shared
        let rows = paths.map { path -> ProjectQuickPickItem in
            let folder = !path.hasSuffix(".code-workspace")
            let url = URL(fileURLWithPath: path, isDirectory: folder)
            return ProjectQuickPickItem(ProjectTarget(url: url, isFolder: folder), pinned: path == paths.first) { open(path) }
        }
        let panel = ProjectQuickPickPanel(frame: NSRect(x: 0, y: 0, width: width, height: 434),
            application: "Visual Studio Code", nameOnly: nameOnly, items: empty ? [] : rows)
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
        XCTAssertEqual(panel.animationBehavior, .none)
        XCTAssertTrue(panel.makeFirstResponder(panel.query))
        return panel
    }

    func testCompositionDoesNotOpenThenExactParentAndKeyboardChooseOnlyOnce() throws {
        var chosen = [String]()
        let panel = try panel { chosen.append($0) }
        let editor = try XCTUnwrap(panel.query.currentEditor() as? NSTextView)
        editor.setMarkedText("hai", selectedRange: NSRange(location: 3, length: 0),
                             replacementRange: NSRange(location: 0, length: 0))
        XCTAssertTrue(editor.hasMarkedText())
        for selector in [#selector(NSResponder.moveDown(_:)), #selector(NSResponder.insertNewline(_:)),
                         #selector(NSResponder.cancelOperation(_:))] {
            XCTAssertFalse(panel.control(panel.query, textView: editor, doCommandBy: selector))
        }
        XCTAssertTrue(chosen.isEmpty)
        editor.unmarkText()
        try panel.typeSearch(" 季  海岸\t线 ")
        XCTAssertEqual(panel.table.numberOfRows, 2)
        try panel.pressSearchKey(kVK_DownArrow)
        XCTAssertEqual(panel.table.selectedRow, 1)
        try panel.pressSearchKey(kVK_UpArrow)
        XCTAssertEqual(panel.table.selectedRow, 0)
        try panel.typeSearch("秋季/海 方案")
        XCTAssertEqual(panel.table.numberOfRows, 1)
        try panel.pressSearchKey(kVK_Return)
        XCTAssertEqual(chosen, [paths[1]])
        XCTAssertTrue(editor.string.isEmpty && panel.query.stringValue.isEmpty)
        XCTAssertEqual(panel.table.numberOfRows, 0)
    }

    func testNameOnlyDoesNotUseParentAndEmptySelectionNeverOpens() throws {
        for empty in [false, true] {
            let panel = try panel(width: 288, nameOnly: true, empty: empty)
            try panel.typeSearch("秋季")
            XCTAssertEqual(panel.table.numberOfRows, 0)
            XCTAssertFalse(panel.empty.isHidden)
            XCTAssertEqual(panel.empty.stringValue, empty ? "此应用没有可用的固定项或最近项目" : "没有匹配的项目")
            try panel.pressSearchKey(kVK_Return)
            try panel.typeSearch("migration 交付")
            XCTAssertEqual(panel.table.numberOfRows, 0)
            try panel.typeSearch("migration 存储")
            XCTAssertEqual(panel.table.numberOfRows, empty ? 0 : 1)
            try panel.pressSearchKey(kVK_Escape)
            XCTAssertTrue(panel.query.stringValue.isEmpty && panel.scope.stringValue.isEmpty)
            XCTAssertNil(panel.scope.toolTip)
            XCTAssertEqual(panel.table.numberOfRows, 0)
        }
    }

    func testFullAccessibleNamesAndAlignedColumnsSurviveCompactAndWideLayouts() throws {
        for width: CGFloat in [288, 320, 572] {
            let panel = try panel(width: width)
            let ui = LaunchGroupUI(window: panel)
            ui.settle()
            let cell = try XCTUnwrap(panel.table.view(atColumn: 0, row: 2, makeIfNecessary: true) as? ProjectQuickPickCell)
            let title = try XCTUnwrap(cell.textField)
            let path = cell.parent
            XCTAssertEqual(path.lineBreakMode, .byTruncatingMiddle)
            XCTAssertEqual(path.textColor, .labelColor)
            XCTAssertEqual(cell.toolTip, paths[2])
            XCTAssertEqual(cell.accessibilityLabel(), paths[2])
            XCTAssertEqual(title.accessibilityLabel(), title.stringValue + "，" + path.stringValue)
            for field in [title, path] {
                XCTAssertTrue(cell.bounds.contains(field.convert(field.bounds, to: cell)))
                XCTAssertGreaterThan(field.bounds.width, 78)
            }
            XCTAssertLessThan(title.convert(title.bounds, to: cell).maxX, path.convert(path.bounds, to: cell).minX)
            XCTAssertGreaterThan(panel.query.bounds.width, 100)
            try panel.typeSearch(String(repeating: "用户体验", count: 50))
            ui.settle()
            let content = try XCTUnwrap(panel.contentView)
            XCTAssertTrue(content.bounds.contains(panel.query.convert(panel.query.bounds, to: content)))
            panel.clear()
            XCTAssertNil(cell.toolTip)
            XCTAssertTrue(title.stringValue.isEmpty && path.stringValue.isEmpty)
            XCTAssertTrue(title.accessibilityLabel()?.isEmpty ?? true)
            XCTAssertTrue(cell.accessibilityLabel()?.isEmpty ?? true)
        }
    }
}
