import AppKit
import XCTest
@testable import DockEcho

final class PreviewPanelTests: XCTestCase {
    func testMaterialMaskHasTransparentCornersAndFixedCapInsets() throws {
        _ = NSApplication.shared
        let view = PreviewPanel().content
        let radius = try XCTUnwrap(view.layer).cornerRadius
        let mask = try XCTUnwrap(view.maskImage)
        let insets = mask.capInsets
        XCTAssertEqual([insets.top, insets.left, insets.bottom, insets.right],
                       Array(repeating: radius, count: 4))
        XCTAssertEqual(mask.resizingMode, .stretch)

        let pixels = try XCTUnwrap(mask.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0) })
        let right = pixels.pixelsWide - 1, top = pixels.pixelsHigh - 1
        for x in [0, right] {
            for y in [0, top] {
                XCTAssertEqual(try XCTUnwrap(pixels.colorAt(x: x, y: y)).alphaComponent, 0)
            }
        }
        for (x, y) in [(right / 2, 0), (0, top / 2), (right / 2, top / 2)] {
            XCTAssertEqual(try XCTUnwrap(pixels.colorAt(x: x, y: y)).alphaComponent, 1)
        }
    }
}
