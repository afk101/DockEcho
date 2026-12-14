import AppKit
import XCTest
@testable import DockEcho

/// 不改变任何真实应用的可见性。仅替换 NSWorkspace 返回的进程状态。
private final class MarkInstance: NSRunningApplication, @unchecked Sendable {
    var location: URL?
    var hiddenNow = true
    var ready = true
    var stopped = false
    var pid: pid_t = 1
    var identifier = "example.synthetic"
    var binary: String? = "Sample"

    override var bundleURL: URL? { location }
    override var executableURL: URL? { binary.flatMap { location?.appendingPathComponent("Contents/MacOS/\($0)") } }
    override var bundleIdentifier: String? { identifier }
    override var processIdentifier: pid_t { pid }
    override var isFinishedLaunching: Bool { ready }
    override var isTerminated: Bool { stopped }
    override var isActive: Bool { false }
    override var isHidden: Bool { hiddenNow }
}

@MainActor
final class RunningAppMarkTests: XCTestCase {
    func testAllInstancesMustBeKnownHiddenAtTheSameCurrentInstallation() throws {
        let apps = ToolApplications()
        defer { apps.clean() }
        let a = MarkInstance(), b = MarkInstance()
        let url = try apps.make("A")
        a.location = url
        b.pid = 2
        b.location = try apps.make("B")
        let item = DockItem(id: a.identifier, url: url, name: "A", isRunning: true, kind: .app,
                            pin: try LaunchTarget(.application, url: url))
        XCTAssertFalse(item.isHidden(in: []))
        XCTAssertFalse(item.isHidden(in: [b]))
        b.hiddenNow = false
        XCTAssertTrue(item.isHidden(in: [b, a]))
        b.location = url
        XCTAssertFalse(item.isHidden(in: [a, b]))
        b.hiddenNow = true
        XCTAssertTrue(item.isHidden(in: [b, a]))
        b.ready = false
        XCTAssertFalse(item.isHidden(in: [a, b]))
        b.ready = true
        b.stopped = true
        XCTAssertFalse(item.isHidden(in: [a, b]))
        b.stopped = false
        b.pid = -1
        XCTAssertFalse(item.isHidden(in: [a, b]))
        b.pid = 2
        b.binary = nil
        XCTAssertFalse(item.isHidden(in: [a, b]))
        b.binary = "Helper"
        XCTAssertFalse(item.isHidden(in: [b]))
        b.binary = "Sample"
        b.identifier = "other"
        XCTAssertFalse(item.isHidden(in: [b]))
        b.identifier = a.identifier
        b.location = nil
        XCTAssertFalse(item.isHidden(in: [b, a]))
        try Data([1]).write(to: url.appendingPathComponent("Contents/MacOS/Sample"), options: .atomic)
        XCTAssertFalse(item.isHidden(in: [a]), "不沿用被替换的固定项身份")
    }

    func testNotificationsRereadOnlyTheAffectedMarksAndRespectProtectionAndFrontmostLine() throws {
        _ = NSApplication.shared
        let f = ShortcutFixture(), apps = ToolApplications()
        defer { f.cleanUp(); apps.clean() }
        let app = MarkInstance()
        let url = try apps.make("A")
        app.location = url
        let running = DockItem(id: app.identifier, url: url, name: "A", isRunning: true, kind: .app, runningOnly: true)
        let stopped = DockItem(id: app.identifier, url: url, name: "A", isRunning: false, kind: .app)
        let icons = IconsView(frame: NSRect(x: 0, y: 0, width: 420, height: 180))
        icons.appearance = NSAppearance(named: .aqua)
        icons.defaults = f.defaults
        var reads = 0
        icons.runningApplications = { id in
            XCTAssertEqual(id, running.id)
            reads += 1
            return [app]
        }
        icons.frontmostApplication = { app }
        func notify(_ name: Notification.Name) {
            NSWorkspace.shared.notificationCenter.post(name: name, object: NSWorkspace.shared,
                userInfo: [NSWorkspace.applicationUserInfoKey: app])
        }
        icons.updateBadges([url.path: "9"])
        icons.updateWindowCounts([running.markKey: 2])
        icons.configure(items: [running, stopped], settings: DockSettings(),
                        style: DockStyle(appearance: DockAppearance(showsWindowCounts: true)))
        let layers = try XCTUnwrap(icons.layer?.sublayers)
        let tile = try XCTUnwrap(layers.first { $0.contents != nil })
        let badge = try XCTUnwrap(tile.contents) as AnyObject
        let count = try XCTUnwrap(tile.sublayers?.first)
        let marks = layers.filter { $0.contents == nil && $0.zPosition == 0 }
        XCTAssertEqual(marks.map(\.isHidden), [false, true])
        let dot = try XCTUnwrap(marks.first)
        let original = dot.frame
        notify(NSWorkspace.didHideApplicationNotification)
        XCTAssertEqual(reads, 0)
        RunningAppMark.hollowWhenHidden.save(defaults: f.defaults)
        XCTAssertEqual(reads, 1)
        let unrelated = MarkInstance()
        unrelated.identifier = "different"
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didUnhideApplicationNotification,
            object: NSWorkspace.shared, userInfo: [NSWorkspace.applicationUserInfoKey: unrelated])
        XCTAssertEqual(reads, 1)
        XCTAssertNil(dot.backgroundColor)
        XCTAssertGreaterThan(dot.borderWidth, 0)
        let ink = dot.borderColor
        icons.updateShelfStyle(DockStyle(appearance: DockAppearance(theme: .light, showsWindowCounts: true)))
        XCTAssertNotEqual(dot.borderColor, ink)
        XCTAssertNil(dot.backgroundColor)
        app.hiddenNow = false
        notify(NSWorkspace.didHideApplicationNotification) // 通知晚到，不能用事件名推测状态。
        XCTAssertEqual(dot.frame, original)
        XCTAssertEqual(dot.borderWidth, 0)
        XCTAssertNotNil(dot.backgroundColor)
        ActiveAppMark.line.save(defaults: f.defaults)
        XCTAssertGreaterThan(dot.bounds.width, dot.bounds.height)
        app.hiddenNow = true
        notify(NSWorkspace.didHideApplicationNotification)
        XCTAssertGreaterThan(dot.borderWidth, 0)
        XCTAssertNil(icons.accessibilityLabel())
        XCTAssertEqual(icons.layer?.sublayers, layers)
        XCTAssertTrue(tile.contents as AnyObject? === badge)
        XCTAssertTrue(tile.sublayers?.first === count)
        XCTAssertTrue(dot.animationKeys()?.isEmpty ?? true)
        app.hiddenNow = false
        notify(NSWorkspace.didUnhideApplicationNotification)
        XCTAssertEqual(dot.borderWidth, 0)
        XCTAssertGreaterThan(dot.bounds.width, dot.bounds.height)
        app.hiddenNow = true
        notify(NSWorkspace.didHideApplicationNotification)
        let before = reads
        f.defaults.set(true, forKey: PreviewPrivacyKeys.presentation)
        notify(NSWorkspace.didHideApplicationNotification)
        XCTAssertEqual(reads, before)
        XCTAssertEqual(dot.borderWidth, 0)
        XCTAssertEqual(dot.frame, original)
        f.defaults.set(false, forKey: PreviewPrivacyKeys.presentation)
        XCTAssertGreaterThan(dot.borderWidth, 0)
        RunningAppMark.original.save(defaults: f.defaults)
        XCTAssertEqual(dot.frame, original)
        XCTAssertEqual(dot.borderWidth, 0)
        icons.configure(items: [running], settings: DockSettings(showIndicators: false))
        let disabled = reads
        RunningAppMark.hollowWhenHidden.save(defaults: f.defaults)
        notify(NSWorkspace.didHideApplicationNotification)
        XCTAssertEqual(reads, disabled)
        let off = try XCTUnwrap(icons.layer?.sublayers?.first { $0.contents == nil && $0.zPosition == 0 })
        XCTAssertTrue(off.isHidden)
        XCTAssertEqual(off.borderWidth, 0)
    }

    func testRingsFitEachEdgeAndSnapToBackingPixels() throws {
        _ = NSApplication.shared
        final class ScaledPanel: NSPanel {
            var scale: CGFloat = 1
            override var backingScaleFactor: CGFloat { scale }
        }
        let f = ShortcutFixture(), apps = ToolApplications()
        defer { f.cleanUp(); apps.clean() }
        let app = MarkInstance(), url = try apps.make("A")
        app.location = url
        let item = DockItem(id: app.identifier, url: url, name: "A", isRunning: true, kind: .app)
        let frame = NSRect(x: 0, y: 0, width: 360, height: 360)
        let panel = ScaledPanel(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        let root = DockRootView(frame: frame)
        panel.contentView = root
        RunningAppMark.hollowWhenHidden.save(defaults: f.defaults)
        root.icons.defaults = f.defaults
        root.icons.runningApplications = { _ in [app] }
        for edge in [DockOrientation.left, .right, .bottom] {
            for size: CGFloat in [16, 64] {
                for scale: CGFloat in [1, 2] {
                    panel.scale = scale
                    root.configure(items: [item], settings: DockSettings(tileSize: size, orientation: edge),
                                   centerTiles: false, style: DockStyle(increaseContrast: true))
                    root.layoutSubtreeIfNeeded()
                    let layers = try XCTUnwrap(root.icons.layer?.sublayers)
                    let tile = try XCTUnwrap(layers.first { $0.contents != nil })
                    let ring = try XCTUnwrap(layers.first { $0.borderWidth > 0 && $0.contents == nil })
                    XCTAssertEqual(ring.contentsScale, scale)
                    XCTAssertGreaterThanOrEqual(ring.bounds.width - 2 * ring.borderWidth, 2)
                    XCTAssertTrue(root.shelfFrame.contains(ring.frame))
                    XCTAssertFalse(tile.frame.intersects(ring.frame))
                    for value in [ring.frame.minX, ring.frame.minY] {
                        XCTAssertEqual(value * scale, (value * scale).rounded())
                    }
                }
            }
        }
    }

    func testInvalidValuesAreNotRewrittenAndShelfPresetsLeaveTheChoiceAlone() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        for bad in ["future", true, 1, ["hollowWhenHidden"], Data()] as [Any] {
            f.defaults.set(bad, forKey: RunningAppMark.key)
            let before = f.defaults.persistentDomain(forName: f.suite) as NSDictionary?
            let page = DisplaySettingsModel(defaults: f.defaults, displays: [])
            XCTAssertEqual(page.runningAppMark, .original)
            XCTAssertTrue(page.usesDefaultAppearance)
            XCTAssertEqual(f.defaults.persistentDomain(forName: f.suite) as NSDictionary?, before)
        }
        let page = DisplaySettingsModel(defaults: f.defaults, displays: [])
        page.runningAppMark = .hollowWhenHidden
        XCTAssertFalse(page.usesDefaultAppearance)
        for preset in [ShelfPreset.paper, .mist, .original] {
            page.presetChoice.wrappedValue = preset
            page.applyPreset(preset, for: page.shelfEditID, online: [])
            XCTAssertEqual(page.appliedPreset, preset)
            XCTAssertEqual(RunningAppMark.load(defaults: f.defaults), .hollowWhenHidden)
        }
        page.resetAppearance()
        XCTAssertTrue(page.usesDefaultAppearance)
        XCTAssertNil(f.defaults.object(forKey: RunningAppMark.key))
    }
}
