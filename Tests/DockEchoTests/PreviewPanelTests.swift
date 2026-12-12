import AppKit
import XCTest
@testable import DockEcho

final class PreviewPanelTests: XCTestCase {
    @MainActor func testHidingDropsTilesEvenBeforePanelAppears() throws {
        _ = NSApplication.shared
        let existing = NSApp.windows
        let controller = PreviewController()
        let view = try XCTUnwrap(NSApp.windows.compactMap { $0 as? PreviewPanel }
            .first { !existing.contains($0) }?.content)
        let window = WindowInfo(element: AXUIElementCreateApplication(getpid()), windowID: 0,
                                pid: getpid(), title: "样例", isMinimized: true)
        _ = view.show(appName: "测试", windows: [window], placeholder: NSImage(), maxWidth: 300)
        XCTAssertFalse(view.isEmpty)
        controller.hideNow()
        XCTAssertTrue(view.isEmpty)
        XCTAssertNil(Thumbnailer.capture([0], maxPoints: 200) { _, _ in XCTFail("missing id") })
    }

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
