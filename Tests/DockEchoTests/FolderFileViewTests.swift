import AppKit
import XCTest
@testable import DockEcho

extension FolderPreviewTests {
    @MainActor func testPageControlsRemainAccessibleAtMinimumWidthAndClearOnReset() throws {
        _ = NSApplication.shared
        let file = try makePreviewFolder().appendingPathComponent(String(repeating: "长标题", count: 18) + ".pdf")
        try samplePDF(file)
        let result = try XCTUnwrap(FolderFilePage.render(try XCTUnwrap(FolderLocalFile(listed: file)), page: 1))
        for size in [NSSize(width: FolderPanelMetrics.minimumWidth, height: 98), NSSize(width: 520, height: 458)] {
            let view = FolderFileView(frame: NSRect(origin: .zero, size: size))
            let window = DockPopoverPanel(content: view)
            window.setContentSize(size)
            view.show(result, name: file.lastPathComponent, page: 1)
            view.layoutSubtreeIfNeeded()
            XCTAssertFalse(window.isVisible)
            XCTAssertEqual(view.title.lineBreakMode, .byTruncatingMiddle)
            XCTAssertEqual(view.title.toolTip, file.lastPathComponent)
            XCTAssertNotNil(view.image.image)
            XCTAssertGreaterThan(view.image.frame.height, 0)
            let buttons = view.subviews.compactMap { $0 as? NSButton }
            XCTAssertEqual(buttons.count, 5)
            XCTAssertTrue(buttons.allSatisfy { !$0.isHidden && view.bounds.contains($0.frame) &&
                $0.refusesFirstResponder && $0.accessibilityLabel()?.isEmpty == false })
            var requests = [Int]()
            view.onPage = { requests.append($0) }
            view.turnPage(by: -1)
            try XCTUnwrap(buttons.first { $0.toolTip?.contains("下一页") == true }).performClick(nil)
            XCTAssertEqual(requests, [2])
            view.zoom(inward: true)
            XCTAssertGreaterThan(view.scroll.magnification, 1)
            view.reset("无法预览")
            XCTAssertEqual(view.scroll.magnification, 1)
            XCTAssertNil(view.image.image)
            XCTAssertNil(view.title.toolTip)
            XCTAssertTrue(view.title.stringValue.isEmpty && view.scroll.isHidden)
            XCTAssertFalse(view.image.accessibilityLabel()?.contains(file.lastPathComponent) == true)
        }
    }
}
