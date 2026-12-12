import AppKit
import ApplicationServices
import Carbon.HIToolbox
import XCTest
@testable import DockEcho

final class TrashMenuTests: XCTestCase {
    func testTrashHasOnlyOpenAndEmptyActions() throws {
        _ = NSApplication.shared
        let view = IconsView(frame: NSRect(x: 0, y: 0, width: 180, height: 90))
        view.trashIsFull = { false }
        let item = DockItem(id: "trash", url: URL(fileURLWithPath: "/"), name: "Trash", isRunning: false, kind: .trash)
        view.configure(items: [item], settings: DockSettings())
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: NSPoint(x: 90, y: 35),
            modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        let menu = try XCTUnwrap(view.menu(for: event))
        XCTAssertEqual(menu.items.count, 3)
        XCTAssertEqual(menu.items.first?.title, TrashMenuConstants.open)
        XCTAssertTrue(menu.items[1].isSeparatorItem)
        XCTAssertEqual(menu.items.last?.title, TrashMenuConstants.empty)
        XCTAssertEqual(menu.items.last?.isEnabled, false)
        XCTAssertEqual(menu.items.compactMap(\.action).map(NSStringFromSelector), ["menuOpen:", "menuEmptyTrash:"])
    }

    func testMatchesOnlyTheOrdinaryFinderCommand() {
        let title = TrashMenuConstants.empty
        let normal = AXMenuItemModifiers.shift.rawValue
        XCTAssertTrue(FinderTrash.matchesEmptyCommand(title: title + "…", key: kVK_Delete, modifiers: normal))
        XCTAssertTrue(FinderTrash.matchesEmptyCommand(title: title, key: kVK_Delete, modifiers: normal))
        XCTAssertFalse(FinderTrash.matchesEmptyCommand(title: title, key: kVK_Delete,
            modifiers: normal | AXMenuItemModifiers.option.rawValue))
        XCTAssertFalse(FinderTrash.matchesEmptyCommand(title: "Other", key: kVK_Delete, modifiers: normal))
        XCTAssertFalse(FinderTrash.matchesEmptyCommand(title: title, key: nil, modifiers: normal))
        XCTAssertFalse(FinderTrash.matchesEmptyCommand(title: title, key: kVK_Delete, modifiers: nil))
    }
}
