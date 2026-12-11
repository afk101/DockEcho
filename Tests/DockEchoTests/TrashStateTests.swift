import AppKit
import XCTest
@testable import DockEcho

final class TrashStateTests: XCTestCase {
    func testFinderTransitionsUpdateTheRasterWithoutReadingTheHomeTrash() throws {
        _ = NSApplication.shared
        let previous = TrashState.isFull
        defer { TrashState.refresh(finderState: previous) }
        let item = DockItem(id: "trash", url: URL(fileURLWithPath: "/"), name: "Trash",
                            isRunning: false, kind: .trash)
        func refresh(_ finderState: Bool) -> Bool {
            TrashState.refresh(finderState: finderState, readHome: {
                XCTFail("A readable Finder state must not enumerate the user's Trash")
                return nil
            })
        }
        func icon() throws -> Data {
            let cg = try XCTUnwrap(IconCache.raster(for: item, points: 64, scale: 1, badge: nil))
            return try XCTUnwrap(NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]))
        }

        _ = refresh(false)
        let empty = try icon()
        XCTAssertTrue(refresh(true))
        XCTAssertNotEqual(try icon(), empty)
        XCTAssertFalse(refresh(true))
        XCTAssertTrue(refresh(false))
        XCTAssertEqual(try icon(), empty)
    }

    func testUnreadableTrashKeepsLastStateAndReadableHomeRemainsAFallback() {
        let previous = TrashState.isFull
        defer { TrashState.refresh(finderState: previous) }
        TrashState.refresh(finderState: false)
        XCTAssertTrue(TrashState.refresh(finderState: nil, readHome: { true }))
        XCTAssertFalse(TrashState.refresh(finderState: nil, readHome: { nil }))
        XCTAssertTrue(TrashState.isFull)
        XCTAssertTrue(TrashState.refresh(finderState: nil, readHome: { false }))
        XCTAssertFalse(TrashState.isFull)
    }
}
