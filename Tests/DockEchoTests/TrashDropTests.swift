import AppKit
import XCTest
@testable import DockEcho

final class TrashDropTests: XCTestCase {
    func testRegistersForFinderFileURLs() {
        _ = NSApplication.shared
        XCTAssertTrue(IconsView().registeredDraggedTypes.contains(.fileURL))
    }

    func testOnlyMovableFilesOverTheTrashAreAccepted() throws {
        _ = NSApplication.shared
        let view = IconsView(frame: NSRect(x: 0, y: 0, width: 320, height: 110))
        let url = URL(fileURLWithPath: "/tmp")
        let folder = DockItem(id: "folder", url: url, name: "Folder", isRunning: false, kind: .folder)
        let trash = DockItem(id: "trash", url: url, name: "Trash", isRunning: false, kind: .trash)
        view.configure(items: [folder, trash], settings: DockSettings())
        let layout = view.metrics.baseLayout(view.items)
        func location(_ i: Int) -> NSPoint {
            NSPoint(x: (view.bounds.width - layout.total) / 2 + layout.centers[i], y: view.metrics.base / 2)
        }
        let drag = FileDrag()
        let p = drag.draggingPasteboard
        defer { p.releaseGlobally() }
        XCTAssertTrue(p.writeObjects([url as NSURL]))
        drag.draggingLocation = location(1)
        XCTAssertEqual(view.draggingEntered(drag), .move)
        drag.draggingLocation = location(0)
        XCTAssertEqual(view.draggingUpdated(drag), [])
        drag.draggingLocation = location(1)
        drag.draggingSourceOperationMask = .copy
        XCTAssertEqual(view.draggingUpdated(drag), [])
        p.clearContents()
        XCTAssertTrue(p.writeObjects([try XCTUnwrap(URL(string: "https://example.invalid/")) as NSURL]))
        drag.draggingSourceOperationMask = .every
        XCTAssertEqual(view.draggingUpdated(drag), [])
    }
}
