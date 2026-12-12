import SwiftUI
import XCTest
@testable import DockEcho

/// Capture only this test's unshown panels. No desktop pixels, running app list, AX or capture permissions.
final class DisplayRenderingTests: XCTestCase {
    @MainActor func testLightAndDarkPagesAndCopies() throws {
        _ = NSApplication.shared
        let name = "DockEcho.DisplayRendering." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let displays = [
            DisplayChoice(id: "A", name: "Studio Display", frame: NSRect(x: 0, y: 0, width: 2560, height: 1440)),
            DisplayChoice(id: "B", name: "Studio Display", frame: NSRect(x: 2560, y: 0, width: 2560, height: 1440))
        ]
        let profile = DisplayPreferences(orientation: .bottom, autohide: false, tileSize: 64)
        profile.save(for: displays[0].id, defaults: defaults)
        let samples = [
            DockAppearance(theme: .light, opacity: 0.80, cornerRadius: 14, showsWindowCounts: true),
            DockAppearance(theme: .dark, opacity: 0.95, cornerRadius: 28, showsWindowCounts: true)
        ]
        var pages = [Data](), copies = [Data]()
        for style in samples {
            style.save(defaults: defaults)
            let page = try renderPage(defaults: defaults, displays: displays, style: style)
            let copy = try renderCopy(settings: profile.applying(to: DockSettings(magnification: true, largeSize: 128)),
                                      style: DockStyle(appearance: DockAppearance.load(defaults: defaults)))
            pages.append(try encode(page, name: "settings-" + style.theme.rawValue))
            copies.append(try encode(copy, name: "copy-" + style.theme.rawValue))
        }
        XCTAssertNotEqual(pages.first, pages.last)
        XCTAssertNotEqual(copies.first, copies.last)
    }

    @MainActor private func renderPage(defaults: UserDefaults, displays: [DisplayChoice],
                                       style: DockAppearance) throws -> NSBitmapImageRep {
        let controller = DockController(realDock: RealDockWatcher(), defaults: defaults, present: { _ in })
        let host = NSHostingView(rootView:
            VStack(alignment: .leading, spacing: SettingsWindowLayout.sectionGap) {
                Text("显示器与外观").font(.title.bold())
                DisplaySettingsPage(controller: controller, displays: { displays })
            }
            .frame(width: 511)
            .padding(28)
            .background(Color(nsColor: .windowBackgroundColor).overlay(Color(nsColor: .separatorColor).opacity(0.32)))
            .environment(\.colorScheme, style.theme == .dark ? .dark : .light)
        )
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.appearance = style.theme.override
        panel.contentView = host
        host.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        XCTAssertFalse(panel.isVisible)
        return bitmap
    }

    @MainActor private func renderCopy(settings: DockSettings, style: DockStyle) throws -> NSBitmapImageRep {
        let window = DockWindow()
        let apps = ["/System/Library/CoreServices/Finder", "/Applications/Safari", "/System/Applications/Messages",
                    "/System/Applications/Notes", "/System/Applications/Photos", "/System/Applications/Mail"]
        let items = apps.map { path in
            let url = URL(fileURLWithPath: path + ".app")
            let name = url.deletingPathExtension().lastPathComponent
            return DockItem(id: name, url: url, name: name, isRunning: name != "Photos", kind: .app)
        }
        window.updateBadges(["Messages": "42", "Mail": "1,234+"])
        window.updateWindowCounts(["Finder": 2, "Safari": 12, "Messages": 3, "Mail": 112])
        window.update(items: items, settings: settings, on: try XCTUnwrap(NSScreen.screens.first),
                      centerTiles: true, style: style)
        let root = try XCTUnwrap(window.contentView as? DockRootView)
        root.layoutSubtreeIfNeeded()
        let shelf = try XCTUnwrap(root.subviews.compactMap { $0 as? NSVisualEffectView }.first)
        let crop = shelf.frame.insetBy(dx: -16, dy: -12).integral
        let scale: CGFloat = 2
        let context = try XCTUnwrap(CGContext(data: nil, width: Int(crop.width * scale), height: Int(crop.height * scale),
                                             bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -crop.minX, y: -crop.minY)
        let layer = try XCTUnwrap(root.layer)
        // A non-ordered panel has no display pass. Commit its layer tree before reading any pixels.
        root.displayIfNeeded()
        layer.layoutIfNeeded()
        CATransaction.flush()
        layer.render(in: context)
        XCTAssertFalse(window.isVisible)
        let image = NSBitmapImageRep(cgImage: try XCTUnwrap(context.makeImage()))
        let x = Int((shelf.frame.minX + 8 - crop.minX) * scale)
        let color = try XCTUnwrap(image.colorAt(x: x, y: image.pixelsHigh / 2)?.usingColorSpace(.sRGB))
        XCTAssertEqual(color.alphaComponent, style.appearance.opacity, accuracy: 0.02)
        if style.appearance.theme == .light {
            XCTAssertGreaterThan(color.redComponent, 0.65)
        } else {
            XCTAssertLessThan(color.redComponent, 0.45)
        }
        let corner = try XCTUnwrap(image.colorAt(x: Int((shelf.frame.minX + 1 - crop.minX) * scale),
                                                  y: Int((crop.maxY - shelf.frame.maxY + 1) * scale)))
        XCTAssertEqual(corner.alphaComponent, 0, accuracy: 0.02)
        // Sample both marks on the third icon in the final composited frame, not just source images.
        let tiles = try XCTUnwrap(root.icons.layer?.sublayers).filter { $0.contents != nil }
        let messages = try XCTUnwrap(tiles.dropFirst(2).first).frame
        func sample(_ x: CGFloat, _ y: CGFloat) throws -> NSColor {
            let px = Int((messages.minX + x * messages.width - crop.minX) * scale)
            let py = Int((crop.maxY - messages.minY - y * messages.height) * scale)
            return try XCTUnwrap(image.colorAt(x: px, y: py)?.usingColorSpace(.sRGB))
        }
        let notification = try sample(0.68, 0.90)
        XCTAssertGreaterThan(notification.redComponent - notification.greenComponent, 0.4)
        let count = try sample(0.10, 0.23)
        XCTAssertEqual(count.alphaComponent, 1, accuracy: 0.02)
        XCTAssertLessThan(max(count.redComponent, count.greenComponent, count.blueComponent), 0.4)
        return image
    }

    private func encode(_ bitmap: NSBitmapImageRep, name: String) throws -> Data {
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        if ProcessInfo.processInfo.environment["DOCKECHO_DISPLAY_EVIDENCE"] == "1" {
            let base = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent(".scratch/dockecho-suite/evidence/displays")
            try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
            try png.write(to: base.appendingPathComponent(name + ".png"), options: .atomic)
        }
        return png
    }
}
