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

    func testOnlyAnExactSystemDotOptsInAndNeverBecomesANumber() {
        XCTAssertEqual(IconBadge(dockLabel: "•"), .dot)
        for mode in NotificationBadgeMode.allCases {
            XCTAssertNil(mode.badge(for: "•"))
            XCTAssertEqual(mode.badge(for: "•", includeSystemDots: true), mode == .dot ? .dot : nil)
            for label in ["0", "００+", "99+", "1,284", "۳٬۴۵۶"] {
                XCTAssertEqual(mode.badge(for: label, includeSystemDots: true), mode.badge(for: label))
            }
            for invalid in ["", "• ", " •", "•\n", "•\u{FE0F}", "••", "•1", "·", "●", "∙", "3 条"] {
                XCTAssertNil(IconBadge(dockLabel: invalid))
                XCTAssertNil(mode.badge(for: invalid, includeSystemDots: true))
            }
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
                        if isRed(color) {
                            red += 1
                        } else if color.alphaComponent * min(color.redComponent, color.greenComponent, color.blueComponent) > 0.95 {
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

    @MainActor func testCompositedTileAtBothScalesOnEveryEdge() throws {
        _ = NSApplication.shared
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        ActiveAppMark.line.save(defaults: defaults)
        let item = DockItem(id: TrashMenuConstants.finderID, url: TrashMenuConstants.finderURL,
                            name: "访达", isRunning: true, kind: .app)
        let window = DockWindow(defaults: defaults)
        defer { window.close() }
        let root = try XCTUnwrap(window.contentView as? DockRootView)
        let finder = try XCTUnwrap(NSRunningApplication.runningApplications(withBundleIdentifier: item.id).first)
        root.icons.frontmostApplication = { finder }
        let style = DockStyle(appearance: DockAppearance(showsWindowCounts: true), reduceMotion: true)
        window.updateWindowCounts([item.id: 128])
        for scale: CGFloat in [1, 2] {
            let screen = try XCTUnwrap(NSScreen.screens.first { $0.backingScaleFactor == scale } ?? NSScreen.screens.first)
            for edge in [DockOrientation.left, .bottom, .right] {
                for size: CGFloat in [16, 128] {
                    let settings = DockSettings(tileSize: size, magnification: true, orientation: edge)
                    window.update(items: [item], settings: settings, on: screen, style: style)
                    root.layoutSubtreeIfNeeded()
                    let layers = try XCTUnwrap(root.icons.layer?.sublayers)
                    let tile = try XCTUnwrap(layers.first { $0.contents != nil })
                    let active = try XCTUnwrap(layers.first { $0.contents == nil && $0.zPosition == 0 })
                    let count = try XCTUnwrap(tile.sublayers?.first)
                    XCTAssertFalse(root.icons.metrics.settings.magnification)
                    XCTAssertNotEqual(active.frame.width, active.frame.height)
                    XCTAssertFalse(active.frame.intersects(tile.frame))
                    // 窗口数位图在高密度屏上可能大于请求尺寸，应按实际栅格检查。
                    let lower = NSBitmapImageRep(cgImage: try XCTUnwrap(count.contents) as! CGImage)
                    let band = Int(ceil(CGFloat(lower.pixelsHigh) * DockBadgeConstants.heightFraction))
                    for y in 0..<band {
                        for x in 0..<lower.pixelsWide where lower.colorAt(x: x, y: y)?.alphaComponent != 0 {
                            XCTFail("窗口数量进入通知带：\(x), \(y)")
                            return
                        }
                    }
                    XCTAssertGreaterThan(try XCTUnwrap(lower.colorAt(x: lower.pixelsWide / 5,
                                                                     y: lower.pixelsHigh * 4 / 5)).alphaComponent, 0.95)
                    for mode in NotificationBadgeMode.allCases {
                        window.updateBadges([item.url.path: "1,234+"], mode: mode)
                        let image = try composite(tile, pixels: Int(size * scale))
                        let red = redPixels(in: image)
                        XCTAssertEqual(red > 0, mode != .hidden, "\(edge), \(size) @\(scale)x, \(mode)")
                        window.updateBadges([item.url.path: "•"], mode: mode, includeSystemDots: true)
                        let symbol = try composite(tile, pixels: Int(size * scale))
                        XCTAssertEqual(redPixels(in: symbol), mode == .dot ? red : 0, "\(edge), \(size) @\(scale)x, \(mode)")
                        XCTAssertTrue(tile.sublayers?.first === count)
                        XCTAssertTrue(tile.animationKeys()?.isEmpty ?? true)
                    }
                }
            }
        }
    }

    private func composite(_ layer: CALayer, pixels: Int) throws -> NSBitmapImageRep {
        let context = try XCTUnwrap(CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let factor = CGFloat(pixels) / layer.bounds.width
        context.scaleBy(x: factor, y: factor)
        layer.render(in: context)
        return NSBitmapImageRep(cgImage: try XCTUnwrap(context.makeImage()))
    }

    private func isRed(_ color: NSColor) -> Bool {
        // 访达图标的透明边缘有反预乘后的纯红像素（透明度仅 1/255），要比较实际可见色差。
        color.alphaComponent * (color.redComponent - max(color.greenComponent, color.blueComponent)) > 0.4
    }

    private func redPixels(in image: NSBitmapImageRep) -> Int {
        let band = Int(ceil(CGFloat(image.pixelsHigh) * DockBadgeConstants.heightFraction))
        var red = 0
        for y in 0..<image.pixelsHigh {
            for x in 0..<image.pixelsWide {
                guard let color = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), isRed(color) else { continue }
                if y >= band { XCTFail("通知绘制超出上沿：\(x), \(y)"); return 0 }
                red += 1
            }
        }
        return red
    }
}
