import AppKit
import XCTest
@testable import DockEcho

final class DockFileDropTests: XCTestCase {
    @MainActor func testDroppingFilesOnAnApplicationNeverNegotiatesAMove() throws {
        _ = NSApplication.shared
        let view = IconsView(frame: NSRect(x: 0, y: 0, width: 320, height: 110))
        let app = try XCTUnwrap(NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder"))
        let item = DockItem(id: "com.apple.finder", url: app, name: "Finder", isRunning: true, kind: .app)
        view.configure(items: [item], settings: DockSettings())
        let drag = FileDrag()
        defer { drag.draggingPasteboard.releaseGlobally() }
        let defaults = UserDefaults.standard
        let original = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(original, forName: UserDefaults.argumentDomain) }
        drag.draggingLocation = NSPoint(x: view.bounds.midX, y: view.metrics.base / 2)
        XCTAssertTrue(drag.draggingPasteboard.writeObjects([FileManager.default.temporaryDirectory as NSURL]))
        XCTAssertEqual(view.draggingEntered(drag), .copy)
        drag.draggingSourceOperationMask = .move
        XCTAssertEqual(view.draggingUpdated(drag), [])
        drag.draggingSourceOperationMask = .copy
        XCTAssertEqual(view.draggingUpdated(drag), .copy)
        defaults.setVolatileDomain(original.merging(["openFilesOnDrop": false]) { _, v in v },
                                   forName: UserDefaults.argumentDomain)
        XCTAssertEqual(view.draggingUpdated(drag), [])
        XCTAssertFalse(view.performDragOperation(drag))
    }
}

/// Simulates the source of a drag, with an isolated AppKit pasteboard.
final class FileDrag: NSObject, NSDraggingInfo {
    let draggingPasteboard = NSPasteboard.withUniqueName()
    var draggingLocation: NSPoint = .zero
    var draggingSourceOperationMask = NSDragOperation.every
    var draggingDestinationWindow: NSWindow?
    var draggingSource: Any?
    let draggingSequenceNumber = 1
    let draggedImageLocation = NSPoint.zero
    var draggedImage: NSImage?
    var draggingFormation: NSDraggingFormation = .none
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 0
    let springLoadingHighlight = NSSpringLoadingHighlight.none

    func slideDraggedImage(to point: NSPoint) {}
    func resetSpringLoading() {}
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions = [], for view: NSView?,
                                classes classArray: [AnyClass],
                                searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
                                using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
}
