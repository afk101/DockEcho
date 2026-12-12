import AppKit
import XCTest
@testable import DockEcho

/// A synthetic timeline supplies exactly the same frame to the window sampler and the diagram.
/// Composite the unshown panel's own layer at its actual position and alpha. Never read a screen.
@MainActor
final class OverlapRenderingTests: XCTestCase {
    func testTimelineWindowAndEdgeReveal() throws {
        _ = NSApplication.shared
        let suite = UUID().uuidString
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let copy = DockWindow(defaults: defaults)
        defer { copy.close(); defaults.removePersistentDomain(forName: suite) }
        let items = ["Finder", "Photos", "Messages", "Notes", "TextEdit", "Mail"].map { name in
            let root = name == "Finder" ? "/System/Library/CoreServices/" : "/System/Applications/"
            return DockItem(id: name, url: URL(fileURLWithPath: root + name + ".app"),
                            name: name, isRunning: name == "Finder", kind: .app)
        }
        let style = DockStyle(appearance: DockAppearance(theme: .light), reduceMotion: true)
        copy.update(items: items, settings: DockSettings(tileSize: 48), on: screen, style: style, hideOnOverlap: true)
        let shelf = try XCTUnwrap(copy.overlapShelf)
        let frame = screen.frame
        let crop = CGRect(x: frame.midX - 240, y: frame.minY, width: 480, height: 184)
        let clear = CGRect(x: crop.minX + 26, y: crop.minY + 86, width: 428, height: 88)
        let covered = clear.offsetBy(dx: 0, dy: -78)
        let away = NSPoint(x: frame.midX, y: frame.midY)
        let edge = NSPoint(x: frame.midX, y: frame.minY + 1)
        let start = Date()
        func sample(_ timeline: CGRect, _ t: TimeInterval) {
            var row = RunningSample.row(0)
            row[kCGWindowBounds as String] = ScreenGeometry.quartz(fromCocoa: timeline).dictionaryRepresentation
            let counts = DockWindowCounts.counts(in: [row], owners: [1: "editor"], shelves: [copy.displayID: shelf])
            let now = start.addingTimeInterval(t)
            copy.receiveOverlap(counts.overlapping.contains(copy.displayID), for: shelf, started: now, now: now)
            copy.autohideTick(mouse: away, now: now)
            copy.autohideTick(mouse: away, now: now.addingTimeInterval(0.2))
        }
        sample(clear, 0)
        let before = try render(copy, crop, clear, "clear", visible: true)
        sample(covered, 1)
        sample(covered, 2)
        let hidden = try render(copy, crop, covered, "hidden", visible: false)
        copy.autohideTick(mouse: edge, now: start.addingTimeInterval(2.3))
        let revealed = try render(copy, crop, covered, "edge", visible: true)
        XCTAssertNotEqual(hidden, revealed)
        sample(covered, 3)
        XCTAssertEqual(copy.alphaValue, 0)
        sample(clear, 4)
        sample(clear, 5)
        XCTAssertEqual(try render(copy, crop, clear, nil, visible: true), before)
    }

    private func render(_ copy: DockWindow, _ crop: CGRect, _ timeline: CGRect, _ name: String?,
                        visible: Bool) throws -> Data {
        XCTAssertFalse(copy.isVisible)
        XCTAssertEqual(copy.alphaValue, visible ? 1 : 0)
        XCTAssertEqual(copy.ignoresMouseEvents, !visible)
        let view = try XCTUnwrap(copy.contentView)
        view.displayIfNeeded()
        view.layer?.layoutIfNeeded()
        CATransaction.flush()
        let context = try XCTUnwrap(CGContext(data: nil, width: Int(crop.width) * 2, height: Int(crop.height) * 2,
                                               bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.scaleBy(x: 2, y: 2)
        context.translateBy(x: -crop.minX, y: -crop.minY)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        let sky = NSColor(srgbRed: 0.53, green: 0.77, blue: 0.89, alpha: 1)
        NSGradient(starting: sky, ending: .systemIndigo)?.draw(in: crop, angle: 70)
        NSColor(white: 0.13, alpha: 1).setFill()
        NSBezierPath(roundedRect: timeline, xRadius: 10, yRadius: 10).fill()
        for i in 0..<41 {
            let x = timeline.minX + 14 + CGFloat(i * 10)
            NSColor.lightGray.setFill()
            NSRect(x: x, y: timeline.maxY - 14, width: 1, height: i % 5 == 0 ? 7 : 3).fill()
        }
        for (index, color) in [NSColor.systemBlue, .systemTeal, .systemPurple, .systemOrange].enumerated() {
            color.setFill()
            let bar = NSRect(x: timeline.minX + 13 + CGFloat(index * 101), y: timeline.minY + 37, width: 99, height: 30)
            NSBezierPath(roundedRect: bar, xRadius: 4, yRadius: 4).fill()
        }
        NSColor.systemGreen.setFill()
        let audio = NSRect(x: timeline.minX + 13, y: timeline.minY + 10, width: timeline.width - 26, height: 23)
        NSBezierPath(roundedRect: audio, xRadius: 4, yRadius: 4).fill()
        NSColor.white.setFill()
        NSRect(x: timeline.midX - 28, y: timeline.minY + 6, width: 1.5, height: 75).fill()
        NSGraphicsContext.restoreGraphicsState()
        context.translateBy(x: copy.frame.minX, y: copy.frame.minY)
        context.setAlpha(copy.alphaValue)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        try XCTUnwrap(view.layer).render(in: context)
        context.endTransparencyLayer()
        let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(context.makeImage()))
        if let name, ProcessInfo.processInfo.environment["DOCKECHO_OVERLAP_RENDER"] == "1" {
            try OverlapSettingsTests.save(bitmap, name)
        }
        return try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
    }
}
