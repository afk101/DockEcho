import AppKit
import XCTest
@testable import DockEcho

@MainActor
final class DragWindowListTests: XCTestCase {
    private let screen = NSRect(x: -1024, y: 80, width: 1024, height: 768)
    private func rows(_ names: [String]) -> [DragWindowRow] {
        names.enumerated().map { index, name in
            let info = WindowInfo(element: AXUIElementCreateApplication(pid_t(index + 901)), windowID: 0,
                                  pid: 921, title: name, isMinimized: false)
            let frame = screen.insetBy(dx: 260, dy: 110).offsetBy(dx: index.isMultiple(of: 2) ? -240 : 210, dy: 0)
            return DragWindowRow(window: info, frame: frame)
        }
    }

    func testNonKeyListRejectsEveryDropAndScrubsLabels() throws {
        _ = NSApplication.shared
        let titles = ["草稿", "草稿", "十二月活动安排及最新修改意见（长标题测试）", ""]
        let list = try XCTUnwrap(DragWindowList(app: "文稿编辑器", display: screen, rows: rows(titles), available: screen.size))
        let size = list.frame.size
        let panel = DockPopoverPanel(content: list)
        panel.setContentSize(size)
        XCTAssertEqual(list.bounds.size, size)
        defer { panel.close() }
        XCTAssertFalse(panel.canBecomeKey || panel.canBecomeMain)
        XCTAssertTrue(list.registeredDraggedTypes.contains(.fileURL))
        XCTAssertTrue(list.wantsPeriodicDraggingUpdates())
        let drag = FileDrag()
        defer { drag.draggingPasteboard.releaseGlobally() }
        drag.draggingDestinationWindow = panel
        list.onUpdate = { [weak list] _, hit in list?.hovered = hit }
        var cancelled = 0
        list.onCancel = { _ in cancelled += 1 }
        func visit(_ point: NSPoint, hit: DragWindowList.Hit?) {
            drag.draggingLocation = list.convert(point, to: nil)
            XCTAssertEqual(list.draggingEntered(drag), [])
            XCTAssertEqual(list.draggingUpdated(drag), [])
            XCTAssertEqual(list.hovered, hit)
        }
        visit(.zero, hit: nil)
        try capture(list, .aqua, "list-light")
        let target = list.rowFrame(1)
        visit(NSPoint(x: target.midX, y: target.midY), hit: .window(1))
        try capture(list, .darkAqua, "list-dark")
        XCTAssertFalse(list.prepareForDragOperation(drag))
        XCTAssertFalse(list.performDragOperation(drag))
        list.draggingExited(drag)
        list.draggingEnded(drag)
        XCTAssertEqual(cancelled, 4)
        list.clear()
        XCTAssertNil(list.hovered)
        XCTAssertTrue(list.rows.isEmpty)
        XCTAssertNil(list.hit(at: NSPoint(x: target.midX, y: target.midY)))
        XCTAssertFalse(panel.isVisible)
    }

    func testCompactListCanReachLastWindowAndBack() throws {
        _ = NSApplication.shared
        let many = rows(Array(repeating: "另一份同名文档", count: 17))
        XCTAssertNil(DragWindowList(app: "", display: screen, rows: many, available: .zero))
        let size = NSSize(width: DragWindowLayout.minimumWidth, height: 170)
        let list = try XCTUnwrap(DragWindowList(app: "编辑器", display: screen, rows: many, available: size))
        let preferred = list.frame.size
        let panel = DockPopoverPanel(content: list)
        panel.setContentSize(preferred)
        XCTAssertEqual(list.bounds.size, preferred)
        defer { panel.close() }
        XCTAssertLessThanOrEqual(list.bounds.height, size.height)
        func turn(_ want: Int) throws {
            let hits = (0..<Int(size.width)).compactMap { list.hit(at: NSPoint(x: CGFloat($0), y: 20)) }
            let target = try XCTUnwrap(hits.first { $0 == .page(want) })
            guard case .page(let index) = target else { return XCTFail() }
            list.turn(to: index)
        }
        for page in 1...8 { try turn(page) }
        let rect = list.rowFrame(16)
        XCTAssertEqual(list.hit(at: NSPoint(x: rect.midX, y: rect.midY)), .window(16))
        XCTAssertNil(list.hit(at: NSPoint(x: rect.midX, y: rect.midY + rect.height)))
        try capture(list, .aqua, "compact-last")
        try turn(7)
        XCTAssertEqual(list.hit(at: NSPoint(x: rect.midX, y: rect.midY)), .window(14))
        XCTAssertFalse(panel.isVisible)
    }

    private func capture(_ view: NSView, _ appearance: NSAppearance.Name, _ name: String) throws {
        guard ProcessInfo.processInfo.environment["DOCKECHO_DRAG_PREVIEWS"] == "1" else { return }
        view.window?.appearance = NSAppearance(named: appearance)
        view.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(".build/drag-previews")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try png.write(to: folder.appendingPathComponent(name + ".png"))
    }
}
