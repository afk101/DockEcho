import AppKit
import XCTest
@testable import DockEcho

@MainActor
final class CopyWindowListTests: XCTestCase {
    func testKeyboardListKeepsOrdinalAndScreenAcrossScrollAndRetiresFocus() throws {
        _ = NSApplication.shared
        let panel = PreviewPanel()
        let content = panel.content
        let windows = (1...4).map {
            WindowInfo(element: AXUIElementCreateApplication(pid_t(-$0)), windowID: 0, pid: -1,
                       title: "同名文稿", isMinimized: $0 == 4)
        }
        let groups = [PreviewGroup(label: "本屏 · 显示器", windows: [windows[0]]),
                      PreviewGroup(label: "其他屏 2 · 显示器", windows: Array(windows.dropFirst()))]
        for width: CGFloat in [188, 520] {
            panel.appearance = NSAppearance(named: width == 188 ? .darkAqua : .aqua)
            let size = content.showKeyboardList(appName: "文稿", groups: groups, placeholder: NSImage(),
                                                available: NSSize(width: width, height: 168))
            panel.setFrame(NSRect(origin: .zero, size: size), display: false)
            content.layoutSubtreeIfNeeded()
            let scroll = try XCTUnwrap(content.subviews.compactMap { $0 as? NSScrollView }.first)
            let rows = try XCTUnwrap(scroll.documentView?.subviews.compactMap { $0 as? PreviewTileView })
            XCTAssertEqual(rows.count, windows.count)
            XCTAssertLessThanOrEqual(size.width, width)
            XCTAssertLessThanOrEqual(size.height, 168)
            XCTAssertTrue(rows[0].acceptsFirstResponder)
            XCTAssertTrue(rows[1].accessibilityLabel()?.contains("第 2 个，共 4 个") == true)
            let hint = try XCTUnwrap(content.subviews.compactMap { $0 as? NSTextField }.first {
                $0.stringValue.contains("Esc")
            })
            XCTAssertGreaterThanOrEqual(hint.frame.width, hint.intrinsicContentSize.width)
            XCTAssertFalse(hint.frame.intersects(scroll.frame))
            for (delta, expected) in [(0, 0), (-1, 0), (1, 1), (1, 2), (1, 3), (1, 3), (-1, 2)] {
                XCTAssertTrue(content.focusKeyboardRow(offset: delta, contrast: width == 188))
                let row = rows[expected]
                XCTAssertTrue(panel.firstResponder === row)
                XCTAssertEqual(rows.filter { $0.isAccessibilitySelected() }, [row])
                XCTAssertEqual(row.layer?.borderWidth, width == 188 ? 3 : 2)
                XCTAssertTrue(row.visibleRect.contains(row.bounds.insetBy(dx: 1, dy: 1)))
                let label = try XCTUnwrap(row.accessibilityLabel())
                XCTAssertTrue(label.contains("同名文稿"))
                XCTAssertTrue(label.contains(expected == 0 ? "本屏" : "其他屏 2"))
                XCTAssertEqual(label.contains("已最小化"), expected == 3)
                XCTAssertTrue(row.accessibilityHelp()?.contains("原屏") == true)
            }
            content.clear()
            for row in rows {
                XCTAssertFalse(row.isAccessibilitySelected())
                XCTAssertFalse(row.accessibilityPerformPress())
                XCTAssertNil(row.accessibilityLabel())
            }
        }
    }
}
