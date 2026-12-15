import AppKit
import XCTest
@testable import DockEcho

/// 仅替换系统角标输入与主屏底图就绪信号，副本使用真实屏幕和图层，不上屏。
private final class BadgeSource: DockMonitoring, DockCovering {
    var visibleDock: VisibleDock? { nil }
    var dockDisplay: CGDirectDisplayID? { CGMainDisplayID() }
    var coveredDisplay: CGDirectDisplayID? { dockDisplay }
    var diagnostics: String { "test" }
    var onVisibilityChange: (() -> Void)?
    var duringRead: (() -> Void)?
    var label: String?
    private(set) var reads = 0

    func trackBounds(_ enabled: Bool) {}
    func update(_ region: DockCoverRegion?) {}
    func badgeLabels() -> [String: String] {
        reads += 1
        let sample = label
        duringRead?()
        return sample.map { [TrashMenuConstants.finderURL.path: $0] } ?? [:]
    }
}

@MainActor
final class NotificationBadgeControllerTests: XCTestCase {
    private let suite = UUID().uuidString
    private lazy var defaults = UserDefaults(suiteName: suite)!
    private let item = DockItem(id: TrashMenuConstants.finderID, url: TrashMenuConstants.finderURL,
                                name: "访达", isRunning: true, kind: .app)

    override func tearDown() {
        MainActor.assumeIsolated { defaults.removePersistentDomain(forName: suite) }
    }

    private func tile(_ window: DockWindow) throws -> CALayer {
        let root = try XCTUnwrap(window.contentView as? DockRootView)
        root.layoutSubtreeIfNeeded()
        return try XCTUnwrap(root.icons.layer?.sublayers?.first { $0.contents != nil })
    }

    private func pixels(_ window: DockWindow) throws -> Data {
        let image = try XCTUnwrap(tile(window).contents) as! CGImage
        return try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
    }

    func testOneReadUpdatesEveryScreenAndChangingTheModeKeepsHoverAndOtherCopies() throws {
        _ = NSApplication.shared
        let first = try XCTUnwrap(NSScreen.screens.first)
        let key = ScreenGeometry.displayKey(first)
        let source = BadgeSource()
        var copies = [CGDirectDisplayID: DockWindow]()
        let host = DockController(realDock: source, defaults: defaults, cover: source) { copies[$0.displayID] = $0 }
        defer { host.copiesHidden = true }
        for other in NSScreen.screens.dropFirst() {
            DisplayPreferences(notificationBadge: .dot).save(for: ScreenGeometry.displayKey(other), defaults: defaults)
        }
        host.observeDisplayPreferences()
        source.label = "7"
        host.refreshBadges()
        host.applyDockSnapshot(DockSettings(), items: [item])
        XCTAssertEqual(copies.count, NSScreen.screens.count)
        let window = try XCTUnwrap(copies[ScreenGeometry.displayID(first)])
        let layer = try tile(window)
        let others = try copies.values.filter { $0 !== window }.map { try tile($0) }
        let previous = others.map { $0.contents as AnyObject? }
        let icons = try XCTUnwrap((window.contentView as? DockRootView)?.icons)
        icons.resumeHover(atWindowPoint: NSPoint(x: layer.frame.midX, y: layer.frame.midY))
        XCTAssertTrue(icons.hovering)
        let seven = try pixels(window)
        DisplayPreferences(notificationBadge: .dot).save(for: key, defaults: defaults)
        let dot = try pixels(window)
        XCTAssertNotEqual(dot, seven)
        source.label = "99+"
        host.refreshBadges()
        XCTAssertEqual(try pixels(window), dot)
        DisplayPreferences(notificationBadge: .hidden).save(for: key, defaults: defaults)
        let plain = try pixels(window)
        XCTAssertNotEqual(plain, dot)
        DisplayPreferences().save(for: key, defaults: defaults)
        let restored = try pixels(window)
        XCTAssertNotEqual(restored, plain)
        XCTAssertNotEqual(restored, seven)
        XCTAssertNotEqual(restored, dot)
        XCTAssertEqual(source.reads, 2)
        XCTAssertTrue(try tile(window) === layer)
        XCTAssertTrue(icons.hovering)
        for (index, other) in copies.values.filter({ $0 !== window }).enumerated() {
            XCTAssertTrue(try tile(other) === others[index])
            XCTAssertTrue(others[index].contents as AnyObject? === previous[index])
        }
        source.label = nil
        host.refreshBadges()
        XCTAssertEqual(try pixels(window), plain)
        icons.resetHover()
    }

    func testSystemDotReprojectsCachedLabelOnOneScreenAndClearsWithTheSource() throws {
        _ = NSApplication.shared
        let first = try XCTUnwrap(NSScreen.screens.first)
        let key = ScreenGeometry.displayKey(first)
        let source = BadgeSource()
        var copies = [CGDirectDisplayID: DockWindow]()
        let host = DockController(realDock: source, defaults: defaults, cover: source) { copies[$0.displayID] = $0 }
        defer { host.copiesHidden = true }
        var profile = DisplayPreferences(notificationBadge: .dot)
        for screen in NSScreen.screens { profile.save(for: ScreenGeometry.displayKey(screen), defaults: defaults) }
        host.observeDisplayPreferences()
        host.applyDockSnapshot(DockSettings(), items: [item])
        let window = try XCTUnwrap(copies[ScreenGeometry.displayID(first)])
        let layer = try tile(window)
        let plain = try pixels(window)
        source.label = "•"
        host.refreshBadges()
        XCTAssertEqual(try pixels(window), plain)
        let others = copies.values.filter { $0 !== window }
        let previous = try others.map { try tile($0).contents as AnyObject? }
        profile.includeSystemDots = true
        profile.save(for: key, defaults: defaults)
        let dot = try pixels(window)
        XCTAssertNotEqual(dot, plain)
        for (index, other) in others.enumerated() {
            XCTAssertTrue(try tile(other).contents as AnyObject? === previous[index])
        }
        profile.includeSystemDots = false
        profile.save(for: key, defaults: defaults)
        XCTAssertEqual(try pixels(window), plain)
        XCTAssertTrue(try tile(window) === layer)
        XCTAssertEqual(source.reads, 1)
        profile.includeSystemDots = true
        profile.save(for: key, defaults: defaults)
        for label in ["0", "3 条", "99+", "•", nil] {
            source.label = label
            host.refreshBadges()
            XCTAssertEqual(try pixels(window), label == "99+" || label == "•" ? dot : plain)
        }
    }

    func testLateReadAfterProtectionAndLateDeliveryToRemovedCopyCannotRestoreBadge() throws {
        _ = NSApplication.shared
        let first = try XCTUnwrap(NSScreen.screens.first)
        let source = BadgeSource()
        let privacy = PreviewPrivacy(defaults: defaults)
        var connected = [first]
        var latest: DockWindow?
        let host = DockController(realDock: source, defaults: defaults, cover: source, privacy: privacy) { latest = $0 }
        host.connectedScreens = { connected }
        defer { host.copiesHidden = true }
        DisplayPreferences(notificationBadge: .dot).save(for: ScreenGeometry.displayKey(first), defaults: defaults)
        host.applyDockSnapshot(DockSettings(), items: [item])
        let original = try XCTUnwrap(latest)
        let plain = try pixels(original)
        source.label = "7"
        host.refreshBadges()
        XCTAssertNotEqual(try pixels(original), plain)
        source.duringRead = {
            privacy.presentationProtected = true
            host.refreshBadges()
            privacy.presentationProtected = false
        }
        source.label = "98"
        host.refreshBadges()
        XCTAssertEqual(source.reads, 2)
        XCTAssertEqual(try pixels(original), plain)
        source.duringRead = {
            connected = []
            host.applyDockSnapshot(DockSettings(), items: [self.item])
            connected = [first]
            host.applyDockSnapshot(DockSettings(), items: [self.item])
        }
        host.refreshBadges()
        source.duringRead = nil
        let replacement = try XCTUnwrap(latest)
        XCTAssertFalse(original === replacement)
        original.updateBadges([item.url.path: "99+"])
        XCTAssertEqual(try pixels(original), plain)
        XCTAssertEqual(try pixels(replacement), plain)
        host.refreshBadges()
        XCTAssertNotEqual(try pixels(replacement), plain)
    }
}
