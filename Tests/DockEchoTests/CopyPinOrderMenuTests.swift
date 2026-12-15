import AppKit
import XCTest
@testable import DockEcho

@MainActor
final class CopyPinOrderMenuTests: XCTestCase {
    func testMenuOnlyOffersCustomPinsAndDoesNotDependOnSwap() throws {
        let f = try SwapFixture()
        defer { f.clean() }
        let system = f.global.applications[0].url
        let copy = try PinSetCopy(f.store, systemPin: system, running: [DockPreviewSample.photos.url])
        defer { copy.host.copiesHidden = true }
        func menu(_ i: Int) throws -> NSMenu {
            let result = try XCTUnwrap(copy.icons.menu(for: copy.event(.rightMouseDown, index: i)))
            result.update()
            return result
        }
        let title = "整理工具集"
        let both = try menu(1)
        XCTAssertTrue(both.items.contains { $0.title.hasPrefix("交换位置") })
        XCTAssertNotNil(both.item(withTitle: title))
        f.defaults.set(false, forKey: CopyPinSwapDefaults.enabled)
        let list = try menu(1)
        let row = try XCTUnwrap(list.item(withTitle: title))
        XCTAssertTrue(row.isEnabled)
        XCTAssertNotNil(list.item(withTitle: "Open"))
        XCTAssertFalse(list.items.contains { $0.title.hasPrefix("交换位置") })
        XCTAssertNil(try menu(0).item(withTitle: title))
        let running = try XCTUnwrap(copy.icons.items.firstIndex(where: { $0.runningOnly }))
        XCTAssertNil(try menu(running).item(withTitle: title))
        // 保留的行、不可见的副本都不能抢占键盘或改写。
        list.performActionForItem(at: list.index(of: row))
        let current = try menu(1)
        current.performActionForItem(at: current.indexOfItem(withTitle: title))
        XCTAssertFalse(copy.icons.holdsShelfOpen)
        XCTAssertFalse(copy.icons.mouseShortcuts.isPressed)
        let privacy = PreviewPrivacy(defaults: f.defaults)
        privacy.excludeApp(f.item(4).id, true)
        XCTAssertNil(try menu(1).item(withTitle: title))
        XCTAssertEqual(f.defaults.attempts, 0)
    }
}
