import AppKit
import XCTest
@testable import DockEcho

final class DockBadgeTests: XCTestCase {
    func testChangingAndClearingCountAtTheSameIconSize() throws {
        _ = NSApplication.shared
        let url = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
        let item = DockItem(id: DockModel.appID(for: url), url: url, name: "Finder", isRunning: true, kind: .app)

        func pixels(badge: String?) throws -> Data {
            let image = try XCTUnwrap(IconCache.raster(for: item, points: 64, scale: 1, badge: badge))
            return try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        }

        let plain = try pixels(badge: nil)
        let seven = try pixels(badge: "7")
        let fortyTwo = try pixels(badge: "42")
        XCTAssertNotEqual(seven, plain)
        XCTAssertNotEqual(fortyTwo, seven)
        XCTAssertEqual(try pixels(badge: nil), plain)
    }
}
