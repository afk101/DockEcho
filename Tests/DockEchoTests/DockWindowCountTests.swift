import AppKit
import XCTest
@testable import DockEcho

final class DockWindowCountTests: XCTestCase {
    func testCountsAggregateOnlyNormalWindowsOfKnownApps() {
        func window(_ pid: Int, layer: Int = 0, alpha: CGFloat = 1, width: CGFloat = 320) -> [String: Any] {
            [kCGWindowOwnerPID as String: pid, kCGWindowLayer as String: layer, kCGWindowAlpha as String: alpha,
             kCGWindowBounds as String: CGRect(x: 0, y: 0, width: width, height: 240).dictionaryRepresentation]
        }
        let sample = [window(1), window(1), window(2), window(3), window(4), window(1, layer: 3),
                      window(2, alpha: 0), window(3, width: 20), [:]]
        XCTAssertEqual(DockWindowCounts.counts(in: sample, owners: [1: "A", 2: "B", 3: "A"]).all, ["A": 3, "B": 1])
        XCTAssertTrue(DockWindowCounts.counts(in: [], owners: [1: "A"]).all.isEmpty)
        XCTAssertNil(DockWindowCounts.read(owners: [:]))
    }

    @MainActor func testCountsNeverPaintInsideNotificationBand() throws {
        _ = NSApplication.shared
        XCTAssertNil(WindowCountBadge.image(count: 0, pixels: 64))
        for size in [16, 32, 64, 128] {
            for count in [1, 42, 120] {
                let image = try XCTUnwrap(WindowCountBadge.image(count: count, pixels: CGFloat(size)))
                let raster = NSBitmapImageRep(cgImage: image)
                // AppKit 可返回 1× 或 2× 表示。按实际像素检查整条通知带和左下角。
                let width = raster.pixelsWide, height = raster.pixelsHigh
                XCTAssertEqual(width, height)
                XCTAssertTrue(width == size || width == 2 * size, "请求 \(size)，实际 \(width)×\(height)")
                let band = Int(ceil(CGFloat(height) * DockBadgeConstants.heightFraction))
                for y in 0..<band {
                    for x in 0..<width {
                        XCTAssertEqual(raster.colorAt(x: x, y: y)?.alphaComponent, 0)
                    }
                }
                XCTAssertGreaterThan(try XCTUnwrap(raster.colorAt(x: width / 5, y: height * 4 / 5)).alphaComponent, 0.95)
            }
        }
    }

    @MainActor func testTwoLabelsChangeIndependentlyWithoutRebuildingIcon() throws {
        _ = NSApplication.shared
        let url = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
        let tiles = [DockItem(id: "A", url: url, name: "A", isRunning: true, kind: .app),
                     DockItem(id: "B", url: url, name: "B", isRunning: false, kind: .app),
                     DockItem(id: "C", url: url, name: "C", isRunning: true, kind: .folder)]
        let view = IconsView(frame: NSRect(x: 0, y: 0, width: 420, height: 180))
        func icons() -> [CALayer] { view.layer?.sublayers?.filter { $0.contents != nil } ?? [] }
        view.updateWindowCounts(["A": 2, "B": 3, "C": 4])
        view.configure(items: tiles, settings: DockSettings())
        XCTAssertTrue(icons().allSatisfy { $0.sublayers?.isEmpty ?? true })
        view.configure(items: tiles, settings: DockSettings(),
                       style: DockStyle(appearance: DockAppearance(showsWindowCounts: true)))
        XCTAssertEqual(icons().compactMap { $0.sublayers?.first }.count, 1)
        let icon = try XCTUnwrap(icons().first)
        let firstCount = try XCTUnwrap(icon.sublayers?.first)
        XCTAssertEqual(firstCount.frame, icon.bounds)
        func bitmap() throws -> AnyObject { try XCTUnwrap(icon.contents) as AnyObject }
        let plain = try bitmap()
        view.updateBadges(["A": "1,234+"])
        let red = try bitmap()
        XCTAssertFalse(plain === red)
        XCTAssertTrue(firstCount === icon.sublayers?.first)
        view.updateWindowCounts(["A": 42])
        let secondCount = try XCTUnwrap(icon.sublayers?.first)
        XCTAssertFalse(firstCount === secondCount)
        XCTAssertTrue(red === (try bitmap()))
        view.updateBadges([:])
        XCTAssertTrue(secondCount === icon.sublayers?.first)
        view.updateBadges(["A": "7"])
        let seven = try bitmap()
        view.updateWindowCounts([:])
        XCTAssertTrue(icon.sublayers?.isEmpty ?? true)
        XCTAssertTrue(seven === (try bitmap()))
    }
}
