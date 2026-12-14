import AppKit
import XCTest
@testable import DockEcho

final class NotificationBadgeRasterTests: XCTestCase {
    func testNumericProjectionKeepsOriginalTextAndDotRequiresANonzeroDigit() {
        for label in ["99+", "1,284", "１.２３４+", "۱٬۲۳۴", "0\u{202F}001", "123456789012345678901234"] {
            XCTAssertEqual(NotificationBadgeMode.number.badge(for: label), .number(label))
            XCTAssertEqual(NotificationBadgeMode.dot.badge(for: label), .dot)
            XCTAssertNil(NotificationBadgeMode.hidden.badge(for: label))
        }
        for zero in ["0", "00", "０+", "٠٬٠٠٠", "0\u{00A0}000+"] {
            XCTAssertEqual(NotificationBadgeMode.number.badge(for: zero), .number(zero))
            XCTAssertNil(NotificationBadgeMode.dot.badge(for: zero))
        }
        for invalid in ["", "•", "-1", "1\n", "1.2", "3 条", "7++", "1,23"] {
            for mode in NotificationBadgeMode.allCases { XCTAssertNil(mode.badge(for: invalid)) }
        }
    }

    @MainActor func testDotIsRedWithAContrastingRimInsideTheTopRightBand() throws {
        _ = NSApplication.shared
        let item = DockItem(id: TrashMenuConstants.finderID, url: TrashMenuConstants.finderURL,
                            name: "访达", isRunning: true, kind: .app)
        for points: CGFloat in [16, 64, 128] {
            for scale: CGFloat in [1, 2] {
                let dot = try XCTUnwrap(IconCache.raster(for: item, points: points, scale: scale, mark: .dot))
                XCTAssertTrue(IconCache.raster(for: item, points: points, scale: scale, mark: .dot) === dot)
                let raster = NSBitmapImageRep(cgImage: dot)
                let width = raster.pixelsWide
                let band = Int(ceil(CGFloat(width) * DockBadgeConstants.heightFraction))
                var red = 0, white = 0
                for y in 0..<band {
                    for x in (width - band)..<width {
                        let color = try XCTUnwrap(raster.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                        if color.redComponent - max(color.blueComponent, color.greenComponent) > 0.4 {
                            red += 1
                        } else if min(color.redComponent, color.greenComponent, color.blueComponent) > 0.95 {
                            white += 1
                        }
                    }
                }
                XCTAssertGreaterThan(red, 0)
                XCTAssertGreaterThan(white, 0)
                let number = try XCTUnwrap(IconCache.raster(for: item, points: points, scale: scale, badge: "7"))
                XCTAssertFalse(number === dot)
                XCTAssertFalse(IconCache.raster(for: item, points: points, scale: scale, badge: nil) === number)
            }
        }
    }
}
