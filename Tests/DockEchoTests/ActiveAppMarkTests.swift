import AppKit
import XCTest
@testable import DockEcho

@MainActor
final class ActiveAppMarkTests: XCTestCase {
    private let suite = UUID().uuidString
    private lazy var defaults = UserDefaults(suiteName: suite)!
    private let finder = DockItem(id: TrashMenuConstants.finderID, url: TrashMenuConstants.finderURL,
                                  name: "访达 · 交互设计与体验研究团队共享工作区", isRunning: true, kind: .app)

    override func tearDown() {
        MainActor.assumeIsolated { defaults.removePersistentDomain(forName: suite) }
    }

    private func runningFinder() throws -> NSRunningApplication {
        // 只取安装身份，不激活访达，也不读取窗口。
        try XCTUnwrap(NSRunningApplication.runningApplications(withBundleIdentifier: finder.id).first)
    }

    private func dots(_ icons: IconsView) throws -> [CALayer] {
        try XCTUnwrap(icons.layer?.sublayers).filter { $0.contents == nil && $0.zPosition == 0 }
    }

    func testOnlyTheVisibleRunningInstallationKeepsTheMark() throws {
        _ = NSApplication.shared
        let app = try runningFinder()
        var reads = 0
        let view = IconsView(frame: NSRect(x: 0, y: 0, width: 450, height: 180))
        view.defaults = defaults
        view.frontmostApplication = { reads += 1; return app }
        let fixtures = ToolApplications()
        defer { fixtures.clean() }
        let peer = DockItem(id: finder.id, url: try fixtures.make("同名副本", identifier: finder.id),
                            name: finder.name, isRunning: true, kind: .app)
        let stopped = DockItem(id: finder.id, url: finder.url, name: finder.name, isRunning: false, kind: .app)
        let other = DockItem(id: "different", url: finder.url, name: finder.name, isRunning: true, kind: .app)
        view.configure(items: [peer, finder, stopped, other], settings: DockSettings())
        let original = try dots(view)
        XCTAssertEqual(original.count, 4)
        XCTAssertEqual(reads, 0)
        XCTAssertTrue(original.allSatisfy { $0.bounds.width == $0.bounds.height })
        ActiveAppMark.line.save(defaults: defaults)
        XCTAssertEqual(original.map { $0.bounds.width > $0.bounds.height }, [false, true, false, false])
        XCTAssertTrue(original[2].isHidden)
        XCTAssertEqual(view.accessibilityLabel(), "前台应用：\(finder.name)")
        view.configure(items: [peer], settings: DockSettings())
        let remaining = try XCTUnwrap(dots(view).first)
        XCTAssertEqual(remaining.bounds.width, remaining.bounds.height)
        XCTAssertNil(view.accessibilityLabel())
        view.configure(items: [], settings: DockSettings())
        XCTAssertTrue(try dots(view).isEmpty)
        view.configure(items: [finder], settings: DockSettings(showIndicators: false))
        let before = reads
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didActivateApplicationNotification, object: nil)
        XCTAssertEqual(reads, before)
        XCTAssertTrue(try XCTUnwrap(dots(view).first).isHidden)
        XCTAssertNil(view.accessibilityLabel())
        view.configure(items: [finder], settings: DockSettings())
        let dot = try XCTUnwrap(dots(view).first)
        XCTAssertGreaterThan(dot.bounds.width, dot.bounds.height)
        defaults.set(true, forKey: PreviewPrivacyKeys.presentation)
        XCTAssertEqual(dot.bounds.width, dot.bounds.height)
        XCTAssertFalse(dot.isHidden)
        XCTAssertFalse(view.isAccessibilityElement())
        XCTAssertNil(view.accessibilityLabel())
        defaults.set(false, forKey: PreviewPrivacyKeys.presentation)
        XCTAssertGreaterThan(dot.bounds.width, dot.bounds.height)
        ActiveAppMark.dot.save(defaults: defaults)
        XCTAssertEqual(dot.bounds.width, dot.bounds.height)
    }

    func testAllEdgesAtMinimumAndMaximumSizesPreserveLayersBadgesAndReduceMotion() throws {
        _ = NSApplication.shared
        let app = try runningFinder()
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let window = DockWindow(defaults: defaults)
        defer { window.close() }
        let root = try XCTUnwrap(window.contentView as? DockRootView)
        let icons = root.icons
        var foreground: NSRunningApplication?
        icons.frontmostApplication = { foreground }
        let peer = DockItem(id: "sample", url: finder.url, name: "J", isRunning: true, kind: .app)
        window.updateBadges([finder.id: "1,284+"])
        window.updateWindowCounts([finder.id: 124])
        let center = NSWorkspace.shared.notificationCenter
        for edge in [DockOrientation.bottom, .left, .right] {
            for size: CGFloat in [16, 64, 128] {
                let theme: DockAppearance.Theme = size == 64 ? .light : .dark
                let style = DockStyle(appearance: DockAppearance(theme: theme, showsWindowCounts: true), reduceMotion: true)
                ActiveAppMark.line.save(defaults: defaults)
                window.update(items: [peer, finder], settings: DockSettings(tileSize: size, magnification: true,
                              orientation: edge), on: screen, style: style)
                root.layoutSubtreeIfNeeded()
                XCTAssertFalse(icons.metrics.settings.magnification)
                // 跨屏更换像素密度时，回调的绘制外观可能与副本主题不同。
                let opposite = try XCTUnwrap(NSAppearance(named: theme == .dark ? .aqua : .darkAqua))
                opposite.performAsCurrentDrawingAppearance { icons.viewDidChangeBackingProperties() }
                let layers = try XCTUnwrap(icons.layer?.sublayers)
                let tile = try XCTUnwrap(layers.last { $0.contents != nil })
                let image = try XCTUnwrap(tile.contents) as AnyObject
                let count = try XCTUnwrap(tile.sublayers?.first)
                let indicators = try dots(icons)
                XCTAssertEqual(indicators.count, 2)
                let dot = indicators[1]
                let original = dot.frame
                let ink = dot.backgroundColor
                root.effectiveAppearance.performAsCurrentDrawingAppearance {
                    XCTAssertEqual(ink, NSColor.labelColor.withAlphaComponent(0.85).cgColor)
                }
                foreground = app
                center.post(name: NSWorkspace.didActivateApplicationNotification, object: nil)
                XCTAssertEqual(dot.backgroundColor, ink)
                XCTAssertEqual(dot.frame.width > dot.frame.height, edge == .bottom)
                XCTAssertNotEqual(dot.frame.width, dot.frame.height)
                XCTAssertEqual(dot.frame.midX, original.midX, accuracy: 0.01)
                XCTAssertEqual(dot.frame.midY, original.midY, accuracy: 0.01)
                XCTAssertFalse(dot.frame.intersects(tile.frame))
                XCTAssertTrue(root.shelfFrame.contains(dot.frame))
                XCTAssertEqual(indicators[0].bounds.width, indicators[0].bounds.height)
                ActiveAppMark.accentLine.save(defaults: defaults)
                root.effectiveAppearance.performAsCurrentDrawingAppearance {
                    XCTAssertEqual(dot.backgroundColor, NSColor.controlAccentColor.cgColor)
                }
                XCTAssertTrue(dot.animationKeys()?.isEmpty ?? true)
                foreground = nil
                center.post(name: NSWorkspace.didTerminateApplicationNotification, object: nil)
                XCTAssertEqual(dot.frame, original)
                XCTAssertEqual(dot.backgroundColor, ink)
                XCTAssertEqual(icons.layer?.sublayers, layers)
                XCTAssertTrue(tile.contents as AnyObject? === image)
                XCTAssertTrue(tile.sublayers?.first === count)
                XCTAssertFalse(window.isVisible)
            }
        }
    }

    func testActivationDuringHoverAndDropDoesNotDisturbTheTarget() throws {
        _ = NSApplication.shared
        let app = try runningFinder()
        defaults.set(true, forKey: FileTrayConstants.openWithDropKey)
        ActiveAppMark.accentLine.save(defaults: defaults)
        let window = DockWindow(defaults: defaults)
        defer { window.close() }
        let root = try XCTUnwrap(window.contentView as? DockRootView)
        let icons = root.icons
        var foreground: NSRunningApplication? = app
        icons.frontmostApplication = { foreground }
        window.update(items: [finder], settings: DockSettings(magnification: true), on: try XCTUnwrap(NSScreen.screens.first))
        root.layoutSubtreeIfNeeded()
        let dot = try XCTUnwrap(dots(icons).first)
        let drag = FileDrag()
        defer { drag.draggingPasteboard.releaseGlobally() }
        let folder = FileManager.default.temporaryDirectory
        XCTAssertTrue(drag.draggingPasteboard.writeObjects([folder as NSURL]))
        drag.draggingDestinationWindow = window
        drag.draggingLocation = NSPoint(x: dot.frame.midX, y: dot.frame.midY)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: drag.draggingLocation,
            modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
        icons.mouseMoved(with: event)
        defer { icons.resetHover() }
        var deliveries = [URL]()
        icons.openDroppedFiles = { urls, target in
            XCTAssertEqual(target.identifier, self.finder.id)
            deliveries += urls
        }
        XCTAssertEqual(icons.draggingEntered(drag), .copy)
        let tile = try XCTUnwrap(icons.layer?.sublayers?.first { $0.contents != nil })
        let border = tile.borderWidth
        XCTAssertGreaterThan(border, 0)
        foreground = nil
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didActivateApplicationNotification, object: nil)
        XCTAssertTrue(icons.hovering)
        XCTAssertTrue(icons.holdsShelfOpen)
        XCTAssertEqual(tile.borderWidth, border)
        XCTAssertEqual(dot.bounds.width, dot.bounds.height)
        XCTAssertTrue(icons.performDragOperation(drag))
        XCTAssertEqual(deliveries, [folder])
        XCTAssertFalse(icons.holdsShelfOpen)
    }
}
