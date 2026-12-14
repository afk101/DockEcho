import AppKit
import Carbon.HIToolbox
import XCTest
@testable import DockEcho

@MainActor
final class WindowSearchLocationPanelTests: XCTestCase {
    private typealias S = PrivacySample

    private func sample(_ pid: pid_t, _ title: String, remote: Bool = false, minimized: Bool = false,
                        verified: Bool = true) -> WindowSearchResult {
        let screen = remote ? S.right : S.left
        let app = WindowSearchApp(pid: pid, bundleID: "org.example.editor\(pid)", name: remote ? "预览" : "文本编辑")
        let window = WindowInfo(element: AXUIElementCreateApplication(pid), windowID: 0, pid: pid,
                                title: title, isMinimized: minimized)
        let frame = NSRect(x: screen.frame.minX + (remote ? 620 : 20), y: remote ? 20 : 400,
                           width: 260, height: 180)
        let location = WindowSearchLocation(frame: frame, source: screen.id, displays: S.screens)
        return WindowSearchResult(app: app, window: window, source: screen.id, screenLabel: remote ? "屏幕 2" : "本屏",
                                  location: verified ? location : nil)
    }

    private func open(_ mode: WindowSearchLocationMode, width: CGFloat = WindowSearchLayout.width) throws -> WindowSearchPanel {
        _ = NSApplication.shared
        let panel = WindowSearchPanel(frame: NSRect(x: 0, y: 0, width: width, height: 434),
                                      frontOnly: false, destination: S.left.id, moveHere: true, locationMode: mode)
        XCTAssertTrue(panel.makeFirstResponder(panel.query))
        XCTAssertEqual(panel.animationBehavior, .none)
        return panel
    }

    private func cell(_ panel: WindowSearchPanel, _ row: Int) throws -> NSTableCellView {
        try XCTUnwrap(panel.table.view(atColumn: 0, row: row, makeIfNecessary: false) as? NSTableCellView)
    }

    func testLateTwinUpdatesExistingCellWithoutRetargetingReturnOrChangingLabelWidth() throws {
        let panel = try open(.duplicates)
        defer { panel.clear() }
        let ui = LaunchGroupUI(window: panel)
        let target = sample(20, "草稿")
        var chosen: WindowSearchResult?
        panel.onChoose = { chosen = $0 }
        panel.append([sample(10, "清单"), target], finished: false)
        ui.settle()
        try panel.pressSearchKey(kVK_DownArrow)
        let first = try XCTUnwrap(cell(panel, 1) as? WindowSearchLocationCell)
        let title = try XCTUnwrap(first.textField)
        let frame = title.convert(title.bounds, to: first)
        let revision = panel.revision
        XCTAssertNil(first.diagram.location)
        panel.append([sample(30, "草稿", remote: true), sample(40, "其他", minimized: true)], finished: true)
        ui.settle()
        XCTAssertTrue(try cell(panel, 1) === first)
        XCTAssertEqual(title.convert(title.bounds, to: first), frame)
        XCTAssertEqual(first.accessibilityHelp(), "窗口位置：左上方")
        XCTAssertEqual(first.diagram.accessibilityLabel(), "窗口位置：左上方")
        XCTAssertEqual(first.diagram.accessibilityRole(), .image)
        XCTAssertEqual(try cell(panel, 2).accessibilityHelp(), "窗口位置：右下方")
        XCTAssertNil((try cell(panel, 0) as? WindowSearchLocationCell)?.diagram.location)
        XCTAssertEqual(panel.table.selectedRow, 1)
        XCTAssertEqual(panel.revision, revision)
        try panel.pressSearchKey(kVK_Return)
        XCTAssertTrue(try XCTUnwrap(chosen).window.isSame(as: target.window))

        try panel.pressSearchKey(kVK_ANSI_1)
        ui.settle()
        XCTAssertNil((try cell(panel, 1) as? WindowSearchLocationCell)?.diagram.location)
        try panel.pressSearchKey(kVK_ANSI_1)
        try panel.typeSearch("草稿")
        ui.settle()
        XCTAssertEqual(try cell(panel, 0).accessibilityHelp(), "窗口位置：左上方")
        try panel.typeSearch("预览 草稿")
        ui.settle()
        XCTAssertEqual(panel.table.numberOfRows, 1)
        XCTAssertNil((try cell(panel, 0) as? WindowSearchLocationCell)?.diagram.location)
        try panel.pressSearchKey(kVK_ANSI_2)
        XCTAssertEqual(panel.table.numberOfRows, 0)
        panel.onDismiss = { [weak panel] in panel?.clear() }
        try panel.pressSearchKey(kVK_Escape)
        XCTAssertTrue(panel.all.isEmpty && panel.query.stringValue.isEmpty)
        XCTAssertEqual(panel.table.numberOfRows, 0)
    }

    func testOffAndSharedCellsNeverOptInAndAllSkipsUnknownOrMinimized() throws {
        let windows = [sample(1, "同名"), sample(2, "同名", remote: true), sample(3, "独立文稿"),
                       sample(4, "未核实", verified: false), sample(5, "最小化", minimized: true)]
        for mode in WindowSearchLocationMode.allCases {
            let panel = try open(mode)
            defer { panel.clear() }
            panel.append(windows, finished: true)
            LaunchGroupUI(window: panel).settle()
            for index in windows.indices {
                let item = try cell(panel, index)
                let expected = mode == .all ? index < 3 : mode == .duplicates && index < 2
                XCTAssertEqual((item as? WindowSearchLocationCell)?.diagram.location != nil, expected)
                XCTAssertFalse(windows[index].cell() is WindowSearchLocationCell)
            }
        }
    }

    func testScrollingAndLateAppendKeepTheChosenWindowAndClearTheDiagramOnDismissal() throws {
        let panel = try open(.duplicates)
        let ui = LaunchGroupUI(window: panel)
        let rows = (1...1000).map { sample(pid_t($0), "文稿 \($0)") }
        panel.append(rows, finished: false)
        panel.select(999)
        ui.settle()
        let target = try XCTUnwrap(cell(panel, 999) as? WindowSearchLocationCell)
        XCTAssertNil(target.diagram.location)
        panel.append([sample(1001, "文稿 1000", remote: true)], finished: true)
        ui.settle()
        XCTAssertEqual(panel.table.selectedRow, 999)
        XCTAssertTrue(panel.table.visibleRect.contains(panel.table.rect(ofRow: 999)))
        XCTAssertNotNil(target.diagram.location)
        panel.clear()
        XCTAssertNil(target.diagram.location)
        XCTAssertNil(target.accessibilityHelp())
        XCTAssertNil(target.toolTip)
    }

    func testDiagramsFitAndYieldToLongTitlesOnNarrowRows() throws {
        let title = "👩🏽‍💻 冬季调研 · 海岸线保护区交通与住宿方案 · 审阅版（含修订记录）.pdf"
        for width: CGFloat in [572, 334, 288] {
            let panel = try open(.all, width: width)
            defer { panel.clear() }
            panel.appearance = NSAppearance(named: width == 572 ? .aqua : .darkAqua)
            panel.append([sample(1, title), sample(2, title, remote: true), sample(3, ""),
                          sample(4, "日程", minimized: true)], finished: true)
            let ui = LaunchGroupUI(window: panel)
            ui.settle()
            for index in 0...1 {
                let row = try XCTUnwrap(cell(panel, index) as? WindowSearchLocationCell)
                let text = try XCTUnwrap(row.textField)
                let box = text.convert(text.bounds, to: row)
                XCTAssertTrue(row.bounds.contains(box))
                XCTAssertGreaterThan(box.width, width / 2)
                XCTAssertTrue(row.toolTip?.contains(title) == true)
                XCTAssertEqual(row.diagram.isHidden, width < 360)
                guard !row.diagram.isHidden else { continue }
                let diagram = row.diagram.convert(row.diagram.bounds, to: row)
                XCTAssertEqual(diagram.size, WindowSearchLocationLayout.size)
                XCTAssertTrue(row.bounds.contains(diagram))
                XCTAssertLessThan(box.maxX, diagram.minX)
                XCTAssertFalse(row.diagram.isFlipped)
                let outlines = try XCTUnwrap(row.diagram.location).outlines(in: row.diagram.bounds)
                XCTAssertTrue(outlines.screen.contains(outlines.window))
                XCTAssertEqual(outlines.window.midX < outlines.screen.midX, index == 0)
                XCTAssertEqual(outlines.window.midY > outlines.screen.midY, index == 0)
            }
            let short = try XCTUnwrap(cell(panel, 2) as? WindowSearchLocationCell)
            guard !short.diagram.isHidden else { continue }
            let diagram = short.diagram.convert(short.diagram.bounds, to: short)
            XCTAssertEqual(diagram.maxX, short.bounds.maxX - WindowSearchLayout.inset, accuracy: 0.5)
        }
    }
}
