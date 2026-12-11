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
        let p = NSPasteboard.withUniqueName()
        defer { p.releaseGlobally() }
        XCTAssertTrue(p.writeObjects([url as NSURL]))
        XCTAssertEqual(view.trashDropOperation(atWindowPoint: location(1), sourceMask: .every, pasteboard: p), .move)
        XCTAssertEqual(view.trashDropOperation(atWindowPoint: location(0), sourceMask: .every, pasteboard: p), [])
        XCTAssertEqual(view.trashDropOperation(atWindowPoint: location(1), sourceMask: .copy, pasteboard: p), [])
        p.clearContents()
        XCTAssertTrue(p.writeObjects([try XCTUnwrap(URL(string: "https://example.invalid/")) as NSURL]))
        XCTAssertEqual(view.trashDropOperation(atWindowPoint: location(1), sourceMask: .every, pasteboard: p), [])
    }
}
