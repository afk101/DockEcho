import SwiftUI
import XCTest
@testable import DockEcho

private final class ShelfScalePanel: NSPanel {
    var scale: CGFloat = 1
    override var backingScaleFactor: CGFloat { scale }
}

/// Capture only this test's unshown panels. No desktop pixels, running app list, AX or capture permissions.
final class DisplayRenderingTests: XCTestCase {
    @MainActor func testSoftShadowTracksOnlyTheDrawnShelfIncludingOriginOnlyChanges() throws {
        _ = NSApplication.shared
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let window = DockWindow(defaults: f.defaults)
        defer { window.close() }
        let root = try XCTUnwrap(window.contentView as? DockRootView)
        let shelf = try XCTUnwrap(root.subviews.compactMap { $0 as? DockShelfView }.first?.layer)
        var style = DockStyle(appearance: DockAppearance(opacity: 0.5, cornerRadius: 36))
        func shadows() -> [CALayer] {
            root.layoutSubtreeIfNeeded()
            return root.layer?.sublayers?.filter { $0.shadowPath != nil } ?? []
        }
        for edge in [DockOrientation.bottom, .left, .right] {
            var settings = DockSettings(tileSize: 16, orientation: edge, edgeDistance: 16)
            style.shelfShadow = .none
            window.update(items: DockPreviewSample.items, settings: settings, on: screen, style: style, hideOnOverlap: true)
            XCTAssertTrue(shadows().isEmpty)
            let before = window.frame
            let overlap = window.overlapShelf
            let layers = root.icons.layer?.sublayers
            style.shelfShadow = .soft
            window.updateShelfStyle(style)
            let shadow = try XCTUnwrap(shadows().first)
            XCTAssertFalse(window.hasShadow)
            XCTAssertEqual(window.frame, before)
            XCTAssertEqual(window.overlapShelf, overlap)
            XCTAssertEqual(root.icons.layer?.sublayers, layers)
            XCTAssertEqual(shadow.frame, shelf.frame)
            XCTAssertEqual(shadow.shadowOpacity, DockShelfShadow.opacity / 2)
            XCTAssertEqual(shadow.shadowPath?.boundingBoxOfPath, shelf.bounds)
            XCTAssertFalse(try XCTUnwrap(shadow.shadowPath).contains(CGPoint(x: 1, y: 1)))
            XCTAssertEqual((shadow.mask as? CAShapeLayer)?.fillRule, .evenOdd)
            XCTAssertNil(shadow.animationKeys())
            // 只调放大倍数会移动底板在窗口内的原点，但不会重新配置底板。
            settings.magnification = true
            settings.customMagnification = 2
            window.update(items: DockPreviewSample.items, settings: settings, on: screen, style: style,
                          hideOnOverlap: true, resizingIcons: true)
            XCTAssertTrue(shadows().first === shadow)
            XCTAssertEqual(shadow.frame, shelf.frame)
        }
        style.appearance.opacity = 0
        window.updateShelfStyle(style)
        XCTAssertTrue(shadows().isEmpty)
        style.reduceTransparency = true
        style.reduceMotion = true
        window.updateShelfStyle(style)
        XCTAssertEqual(shadows().first?.shadowOpacity, DockShelfShadow.opacity)
        style.increaseContrast = true
        window.updateShelfStyle(style)
        XCTAssertTrue(shadows().isEmpty)
        XCTAssertEqual(shelf.borderWidth, 1)
        style.increaseContrast = false
        window.updateShelfStyle(style)
        XCTAssertEqual(shadows().count, 1)
    }

    @MainActor func testSoftShadowAndCutoutFollowBackingScale() throws {
        _ = NSApplication.shared
        let rect = NSRect(x: 0, y: 0, width: 320, height: 80)
        let panel = ShelfScalePanel(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        let host = try XCTUnwrap(panel.contentView)
        host.wantsLayer = true
        let shelf = DockShelfView(frame: rect)
        host.addSubview(shelf)
        shelf.configure(style: DockStyle(shelfShadow: .soft), metrics: DockPreviewSample.metrics)
        for scale: CGFloat in [1, 2, 1] {
            panel.scale = scale
            shelf.viewDidChangeBackingProperties()
            host.layoutSubtreeIfNeeded()
            let shadow = try XCTUnwrap(host.layer?.sublayers?.first { $0.shadowPath != nil })
            XCTAssertEqual(shadow.contentsScale, scale)
            XCTAssertEqual(shadow.mask?.contentsScale, scale)
            XCTAssertEqual(shadow.shadowPath?.boundingBoxOfPath, rect)
        }
    }

    @MainActor func testBorderFollowsBackingScaleThemeAndEffectiveShelfVisibility() throws {
        _ = NSApplication.shared
        let rect = NSRect(x: 0, y: 0, width: 320, height: 80)
        let panel = ShelfScalePanel(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        let shelf = DockShelfView(frame: rect)
        panel.contentView = shelf
        let layer = try XCTUnwrap(shelf.layer)
        var style = DockStyle()
        func apply() { shelf.configure(style: style, metrics: DockPreviewSample.metrics) }
        apply()
        XCTAssertEqual(layer.borderWidth, 0.5)
        XCTAssertEqual(layer.borderColor, NSColor.white.withAlphaComponent(0.3).cgColor)
        // 跟随系统时，同一底板应随窗口的局部外观改变对比色，无需改动偏好。
        style.shelfBorder = .prominent
        panel.appearance = NSAppearance(named: .aqua)
        apply()
        let light = try XCTUnwrap(layer.borderColor)
        panel.appearance = NSAppearance(named: .darkAqua)
        shelf.viewDidChangeEffectiveAppearance()
        XCTAssertNotEqual(layer.borderColor, light)
        for theme in [DockAppearance.Theme.light, .dark] {
            style.appearance.theme = theme
            for material in [DockShelfMaterial.translucent, .solid] {
                style.shelfMaterial = material
                style.shelfBorder = .thin
                apply()
                for scale: CGFloat in [2, 1, 2] {
                    panel.scale = scale
                    shelf.viewDidChangeBackingProperties()
                    XCTAssertEqual(layer.borderWidth * scale, 1)
                }
                let thin = try XCTUnwrap(layer.borderColor)
                style.shelfBorder = .prominent
                apply()
                XCTAssertEqual(layer.borderWidth, 1)
                let color = try XCTUnwrap(layer.borderColor)
                XCTAssertGreaterThan(color.alpha, thin.alpha)
                let rgb = try XCTUnwrap(NSColor(cgColor: color)?.usingColorSpace(.sRGB))
                XCTAssertEqual(rgb.redComponent > 0.5, theme == .dark)
                style.shelfBorder = .none
                apply()
                XCTAssertEqual(layer.borderWidth, 0)
                XCTAssertNil(layer.borderColor)
            }
        }
        style = DockStyle(appearance: DockAppearance(opacity: 0), shelfBorder: .none, increaseContrast: true)
        apply()
        XCTAssertEqual(shelf.alphaValue, 0)
        XCTAssertEqual(layer.borderWidth, 0)
        style.reduceTransparency = true
        apply()
        XCTAssertEqual(shelf.alphaValue, 1)
        XCTAssertEqual(layer.borderWidth, 1)
        style.increaseContrast = false
        apply()
        XCTAssertEqual(layer.borderWidth, 0)
    }

    @MainActor func testTintResolvesInShelfAppearanceAndTracksOnlyTheLiveAccent() throws {
        _ = NSApplication.shared
        let shelf = DockShelfView()
        var accent = NSColor.red
        shelf.accentColor = { accent }
        func overlay() throws -> CGColor {
            try XCTUnwrap(shelf.subviews.last?.layer?.backgroundColor)
        }
        for theme in [DockAppearance.Theme.system, .light, .dark] {
            shelf.appearance = theme.override
            for (material, reduced) in [(DockShelfMaterial.translucent, false), (.solid, false), (.translucent, true)] {
                var style = DockStyle(appearance: DockAppearance(theme: theme, opacity: 0), shelfMaterial: material,
                                      reduceTransparency: reduced)
                func apply() { shelf.configure(style: style, metrics: DockPreviewSample.metrics) }
                apply()
                let base = try overlay()
                style.shelfTint = DockShelfTint(mode: .accent, strength: 0)
                apply()
                XCTAssertEqual(try overlay(), base)
                style.shelfTint.strength = 25
                apply()
                let before = try overlay()
                XCTAssertNotEqual(before, base)
                XCTAssertEqual(shelf.alphaValue, style.usesSolidShelf ? 1 : 0)
                if style.usesSolidShelf { XCTAssertEqual(before.alpha, 1) }
                accent = .blue
                NotificationCenter.default.post(name: NSColor.systemColorsDidChangeNotification, object: nil)
                XCTAssertNotEqual(try overlay(), before)
                style.shelfTint.mode = .custom
                apply()
                let custom = try overlay()
                accent = .red
                NotificationCenter.default.post(name: NSColor.systemColorsDidChangeNotification, object: nil)
                XCTAssertEqual(try overlay(), custom)
                style.shelfTint.mode = .none
                apply()
                XCTAssertEqual(try overlay(), base)
            }
        }
    }

    @MainActor func testPreviewSharesCopyStyleAndKeepsIconsWhenOnlyTheShelfIsHidden() throws {
        _ = NSApplication.shared
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let copy = DockWindow(defaults: defaults)
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let root = try XCTUnwrap(copy.contentView as? DockRootView)
        let real = try XCTUnwrap(root.subviews.compactMap { $0 as? DockShelfView }.first)
        let clear = DockStyle(appearance: DockAppearance(theme: .light, opacity: 0, cornerRadius: 0))

        func render(_ style: DockStyle, badge: NotificationBadgeMode) throws -> Data {
            copy.update(items: DockPreviewSample.items, settings: DockPreviewSample.metrics.settings,
                        on: screen, centerTiles: true, style: style)
            root.layoutSubtreeIfNeeded()
            XCTAssertFalse(copy.isVisible)
            let preview = DockAppearancePreview(style: style, showIndicators: true, activeMark: .line, badge: badge)
            let host = NSHostingView(rootView: VStack { preview }.frame(width: 431))
            let panel = NSPanel(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.contentView = host
            let ui = LaunchGroupUI(window: panel)
            ui.settle()
            let sample = try XCTUnwrap(ui.controls(DockShelfView.self).first)
            XCTAssertEqual(real.blendingMode, .behindWindow)
            XCTAssertEqual(sample.blendingMode, .withinWindow)
            XCTAssertEqual(sample.material, real.material)
            XCTAssertEqual(sample.state, real.state)
            XCTAssertEqual(sample.alphaValue, real.alphaValue)
            XCTAssertEqual(sample.subviews.last?.layer?.backgroundColor, real.subviews.last?.layer?.backgroundColor)
            let solid = style.reduceTransparency || style.shelfMaterial == .solid
            XCTAssertEqual(sample.alphaValue, solid ? 1 : style.appearance.opacity)
            XCTAssertEqual(sample.state, solid ? .inactive : .active)
            XCTAssertEqual(sample.layer?.cornerRadius, real.layer?.cornerRadius)
            XCTAssertEqual(sample.layer?.borderColor, real.layer?.borderColor)
            XCTAssertEqual(sample.layer?.borderWidth, real.layer?.borderWidth)
            XCTAssertEqual(sample.bounds.width, real.bounds.width, accuracy: 1)
            XCTAssertEqual(sample.bounds.height, real.bounds.height, accuracy: 1)
            let rect = sample.convert(sample.bounds, to: host)
            let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: rect))
            host.cacheDisplay(in: rect, to: image)
            return try XCTUnwrap(image.representation(using: .png, properties: [:]))
        }

        // Even at 0% opacity the badge is painted on the icon, not flattened into the shelf.
        XCTAssertNotEqual(try render(clear, badge: .number), try render(clear, badge: .hidden))
        let reduced = DockStyle(appearance: DockAppearance(theme: .dark, opacity: 0, cornerRadius: 36),
                                reduceMotion: true, reduceTransparency: true)
        _ = try render(reduced, badge: .dot)
        XCTAssertEqual(real.state, .inactive)
        XCTAssertEqual(real.layer?.cornerRadius, 36)
        _ = try render(clear, badge: .number)
        XCTAssertEqual(real.alphaValue, 0)
        for theme in [DockAppearance.Theme.light, .dark] {
            let appearance = DockAppearance(theme: theme, opacity: 0, cornerRadius: 14, showsWindowCounts: true)
            let solid = DockStyle(appearance: appearance, shelfMaterial: .solid)
            _ = try render(solid, badge: .number)
            _ = try render(DockStyle(appearance: appearance, shelfMaterial: .solid, shelfBorder: .prominent), badge: .number)
            _ = try render(DockStyle(appearance: appearance, shelfTint: DockShelfTint(mode: .accent)), badge: .number)
            // 同一张合成图同时检查底板内部不透底、圆角外透明、通知和计数仍可见。
            _ = try renderCopy(settings: DockSettings(magnification: true), style: solid, defaults: defaults)
        }
    }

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
                                      style: DockStyle(appearance: DockAppearance.load(defaults: defaults)), defaults: defaults)
            pages.append(try encode(page, name: "settings-" + style.theme.rawValue))
            copies.append(try encode(copy, name: "copy-" + style.theme.rawValue))
        }
        XCTAssertNotEqual(pages.first, pages.last)
        XCTAssertNotEqual(copies.first, copies.last)
    }

    @MainActor func testLocalCopiesAndMirrorShareOneSample() throws {
        _ = NSApplication.shared
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let left = CGRect(x: 0, y: 0, width: 1920, height: 1080), right = left.offsetBy(dx: 1920, dy: 0)
        let screens = [MoveDisplay(id: 1, key: "A", frame: left, visible: left),
                       MoveDisplay(id: 2, key: "B", frame: right, visible: right)]
        let choices = screens.map { DisplayChoice(id: $0.key, name: "Studio Display", frame: $0.frame) }
        print("Running app tests: physical screen frames", NSScreen.screens.map(\.frame))
        let light = DockAppearance(theme: .light, cornerRadius: 18, showsWindowCounts: true)
        let dark = DockAppearance(theme: .dark, cornerRadius: 18, showsWindowCounts: true)
        for style in [light, dark] {
            let compact = style.theme == .dark
            DisplayPreferences(orientation: compact ? .right : .bottom, autohide: false, tileSize: 64,
                               runningItems: .local).save(for: "A", defaults: defaults)
            style.save(defaults: defaults)
            let page = try renderPage(defaults: defaults, displays: choices, style: style, width: compact ? 431 : 511)
            _ = try encode(page, name: "settings-" + style.theme.rawValue, running: true)
        }
        let paths = ["/System/Library/CoreServices/Finder", "/System/Applications/Photos", "/System/Applications/Messages",
                     "/System/Applications/Notes", "/System/Applications/Mail"]
        var items = paths.map { path in
            let url = URL(fileURLWithPath: path + ".app"), title = url.deletingPathExtension().lastPathComponent
            return DockItem(id: title, url: url, name: title, isRunning: title != "Photos", kind: .app,
                            runningOnly: title == "Notes" || title == "Mail")
        }
        items.append(DockItem(id: "separator", url: TrashMenuConstants.finderURL, name: "", isRunning: false, kind: .separator))
        items.append(DockItem(id: "trash", url: TrashMenuConstants.finderURL, name: "Trash", isRunning: false, kind: .trash))
        let rows = [RunningSample.row(50, pid: 2), RunningSample.row(460, pid: 2),
                    RunningSample.row(2180, pid: 2), RunningSample.row(860)]
        let original = RunningSample.read(rows, displays: screens)
        let two = RunningSample.read(rows + [RunningSample.row(2730)], displays: screens)
        func draw(_ name: String, on screen: String, sample: DockWindowCounts, mode: RunningItemMode,
                  edge: DockOrientation, expected: [String]) throws {
            let copy = DockModel.contents(items, on: screen, mode: mode, sample: sample)
            let window = DockWindow(defaults: defaults)
            window.updateBadges(["Messages": "42"])
            window.updateWindowCounts(copy.counts)
            let style = DockStyle(appearance: edge == .bottom ? light : dark, reduceMotion: true)
            window.update(items: copy.items, settings: DockSettings(magnification: true, orientation: edge),
                          on: try XCTUnwrap(NSScreen.screens.first), centerTiles: true, style: style)
            let root = try XCTUnwrap(window.contentView as? DockRootView)
            XCTAssertEqual(root.icons.items.filter(\.runningOnly).map(\.id), expected)
            XCTAssertFalse(root.icons.metrics.settings.magnification)
            let image = try Self.raster(window, style: style)
            _ = try encode(image, name: name, running: true)
            let small = DockMetrics.fitted(DockSettings(tileSize: 128, orientation: edge),
                                           items: copy.items, available: 280)
            XCTAssertLessThanOrEqual(DockMetrics(settings: small).baseLayout(copy.items).total, 280)
        }
        try draw("mirror", on: "A", sample: original, mode: .mirror, edge: .bottom, expected: ["Notes", "Mail"])
        try draw("local-left", on: "A", sample: original, mode: .local, edge: .bottom, expected: ["Notes"])
        try draw("local-right", on: "B", sample: original, mode: .local, edge: .bottom, expected: [])
        try draw("side-dark", on: "B", sample: two, mode: .local, edge: .right, expected: ["Notes"])
    }

    @MainActor private func renderPage(defaults: UserDefaults, displays: [DisplayChoice],
                                       style: DockAppearance, width: CGFloat = 511) throws -> NSBitmapImageRep {
        let controller = DockController(realDock: RealDockWatcher(), defaults: defaults, present: { _ in })
        let host = NSHostingView(rootView:
            VStack(alignment: .leading, spacing: SettingsWindowLayout.sectionGap) {
                Text("显示器与外观").font(.title.bold())
                DisplaySettingsPage(controller: controller, displays: { displays })
            }
            .frame(width: width)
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

    @MainActor private func renderCopy(settings: DockSettings, style: DockStyle, defaults: UserDefaults) throws -> NSBitmapImageRep {
        let window = DockWindow(defaults: defaults)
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
        return try Self.raster(window, style: style)
    }

    @MainActor static func raster(_ window: DockWindow, style: DockStyle) throws -> NSBitmapImageRep {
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
        let solid = style.reduceTransparency || style.shelfMaterial == .solid
        XCTAssertEqual(color.alphaComponent, solid ? 1 : style.appearance.opacity, accuracy: 0.02)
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
        // With magnification disabled, (0.68, 0.90) hits the antialiased edge of "4".
        // Probe the red fill to its left; retain the original magnified-image check.
        let notification = try style.reduceMotion ? sample(0.55, 0.80) : sample(0.68, 0.90)
        XCTAssertGreaterThan(notification.redComponent - notification.greenComponent, 0.4)
        let count = try sample(0.10, 0.23)
        XCTAssertEqual(count.alphaComponent, 1, accuracy: 0.02)
        XCTAssertLessThan(max(count.redComponent, count.greenComponent, count.blueComponent), 0.4)
        return image
    }

    private func encode(_ bitmap: NSBitmapImageRep, name: String, running: Bool = false) throws -> Data {
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let flag = running ? "DOCKECHO_RUNNING_EVIDENCE" : "DOCKECHO_DISPLAY_EVIDENCE"
        if ProcessInfo.processInfo.environment[flag] == "1" {
            let base = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent(".scratch/dockecho-suite")
                .appendingPathComponent(running ? "running-apps/evidence" : "evidence/displays")
            try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
            try png.write(to: base.appendingPathComponent(name + ".png"), options: .atomic)
        }
        return png
    }
}
