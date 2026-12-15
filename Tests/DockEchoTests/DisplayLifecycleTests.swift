import AppKit
import XCTest
@testable import DockEcho

/// Only the native bounds and arrival/loss of the first frame are simulated.
final class SampleDock: DockMonitoring, DockCovering {
    let visibleDock: VisibleDock?
    var dockDisplay: CGDirectDisplayID? { visibleDock?.displayID }
    var onVisibilityChange: (() -> Void)?
    var requested: DockCoverRegion?
    var coveredDisplay: CGDirectDisplayID?
    var diagnostics: String { "sample" }

    init(id: CGDirectDisplayID) {
        let display = CGDisplayBounds(id)
        let rect = CGRect(x: display.midX - 240, y: display.maxY - 68, width: 480, height: 64)
        visibleDock = VisibleDock(displayID: id, pid: 1, frame: rect)
    }

    func badgeLabels() -> [String: String] { [:] }
    func trackBounds(_ enabled: Bool) {}

    func update(_ region: DockCoverRegion?) {
        requested = region
        if region == nil { coveredDisplay = nil }
    }

    func ready(_ ready: Bool) {
        coveredDisplay = ready ? requested?.displayID : nil
        onVisibilityChange?()
    }
}

final class DisplayLifecycleTests: XCTestCase {
    @MainActor func testCopyStatusUsesTheActualCoverRequestAndStopsWaitingAfterFailure() async throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let dock = SampleDock(id: ScreenGeometry.displayID(screen))
        let display = DisplayChoice(id: ScreenGeometry.displayKey(screen), name: "样本", frame: screen.frame)
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let privacy = PreviewPrivacy(defaults: f.defaults)
        var starts = 0
        let cover = DockCover(stream: { _, _ in starts += 1 }, reveal: { _ in XCTFail("no frame") })
        let host = DockController(realDock: dock, defaults: f.defaults, cover: cover, privacy: privacy) {
            _ in XCTFail("no complete backdrop")
        }
        host.connectedScreens = { [screen] }
        host.observeDisplayPreferences()
        func status() -> CopyStatus { host.copyStatus(for: display) }
        XCTAssertEqual(status(), .unknown)
        host.applyDockSnapshot(DockSettings(), items: [DockPreviewSample.front])
        XCTAssertEqual(status(), .native)
        DisplayPreferences(hideOnOverlap: true).save(for: display.id, defaults: f.defaults)
        XCTAssertEqual(status(), .native, "同屏显示本就未开启，不应只建议关闭重叠隐藏")
        DisplayPreferences(isEnabled: false).save(for: display.id, defaults: f.defaults)
        XCTAssertEqual(status(), .disabled)
        host.copiesHidden = true
        XCTAssertEqual(status(), .hiddenAll)
        host.includePrimaryScreen = true
        host.copiesHidden = false
        XCTAssertEqual(status(), .disabled)
        privacy.paused = true
        DisplayPreferences().save(for: display.id, defaults: f.defaults)
        XCTAssertEqual(status(), .restricted)
        host.applyDockSnapshot(DockSettings(orientation: .left))
        privacy.paused = false
        XCTAssertEqual(status(), .unsupported)
        XCTAssertEqual(starts, 0)
        host.applyDockSnapshot(DockSettings())
        XCTAssertEqual(status(), .waiting)
        let stopped = expectation(description: "首帧未到，流结束后刷新说明")
        let observation = host.objectWillChange.first().sink { stopped.fulfill() }
        defer { observation.cancel() }
        await fulfillment(of: [stopped], timeout: 1)
        XCTAssertEqual(status(), .unknown)
        XCTAssertFalse(host.hasVisibleCopies)
        XCTAssertFalse(status().text.hint.contains("权限"))
        XCTAssertEqual(starts, 1)
    }

    @MainActor func testMaterialRefreshKeepsTheSameCopyIconBadgeAndPendingClick() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let dock = SampleDock(id: ScreenGeometry.displayID(screen))
        var shown = [DockWindow]()
        let host = DockController(realDock: dock, defaults: defaults, cover: dock) { shown.append($0) }
        host.connectedScreens = { [screen] }
        var increased = false
        host.readIncreaseContrast = { increased }
        host.observeDisplayPreferences()
        DockAppearance(opacity: 0.67).save(defaults: defaults)
        let model = DisplaySettingsModel(defaults: defaults, displays: [])
        model.shelfMaterial = .solid
        XCTAssertTrue(shown.isEmpty)
        XCTAssertNil(dock.requested)
        defaults.set(true, forKey: "includePrimaryScreen")
        host.applyDockSnapshot(DockSettings(), items: [DockPreviewSample.messages])
        dock.ready(true)
        let window = try XCTUnwrap(shown.first)
        let root = try XCTUnwrap(window.contentView as? DockRootView)
        let shelf = try XCTUnwrap(root.subviews.compactMap { $0 as? DockShelfView }.first)
        XCTAssertEqual(shelf.alphaValue, 1)
        window.appearance = NSAppearance(named: .aqua)
        window.updateBadges([DockPreviewSample.messages.id: "3"])
        root.layoutSubtreeIfNeeded()
        let icons = root.icons
        let layers = try XCTUnwrap(icons.layer?.sublayers)
        let tile = try XCTUnwrap(layers.first { $0.contents != nil })
        let image = try XCTUnwrap(tile.contents) as AnyObject
        let dot = try XCTUnwrap(layers.first { $0.contents == nil && $0.zPosition == 0 })
        let ink = dot.backgroundColor
        var opened: [String] = []
        icons.mouseShortcuts.actions = MouseActions()
        icons.mouseShortcuts.actions.activate = { item, _ in opened.append(item.id) }
        func click(_ type: NSEvent.EventType) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: NSPoint(x: tile.frame.midX, y: tile.frame.midY),
                modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1))
        }
        icons.mouseDown(with: try click(.leftMouseDown))
        let bounds = root.shelfFrame
        let hit = NSPoint(x: tile.frame.midX, y: tile.frame.midY)
        XCTAssertTrue(icons.wantsMouse(atWindowPoint: hit))
        model.shelfBorder = .none
        XCTAssertEqual(shelf.layer?.borderWidth, 0)
        func hasShadow() -> Bool {
            root.layoutSubtreeIfNeeded()
            return root.layer?.sublayers?.contains { $0.shadowPath != nil } == true
        }
        let region = dock.requested
        model.shelfShadow = .soft
        XCTAssertTrue(hasShadow())
        XCTAssertEqual(dock.requested, region)
        let workspace = NSWorkspace.shared.notificationCenter
        increased = true
        workspace.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        XCTAssertTrue(host.increaseContrast)
        XCTAssertFalse(hasShadow())
        XCTAssertEqual(DockShelfShadow.load(defaults: defaults), .soft)
        XCTAssertEqual(shelf.layer?.borderWidth, 1)
        XCTAssertEqual(DockShelfBorder.load(defaults: defaults), .none)
        model.shelfBorder = .thin
        XCTAssertEqual(shelf.layer?.borderWidth, 1)
        increased = false
        workspace.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        XCTAssertFalse(host.increaseContrast)
        XCTAssertTrue(hasShadow())
        XCTAssertEqual(shelf.layer?.borderWidth, 1 / window.backingScaleFactor)
        XCTAssertEqual(DockShelfBorder.load(defaults: defaults), .thin)
        XCTAssertEqual(root.shelfFrame, bounds)
        XCTAssertTrue(icons.wantsMouse(atWindowPoint: hit))
        let untinted = try XCTUnwrap(shelf.subviews.last?.layer?.backgroundColor)
        model.shelfTint.mode = .custom
        XCTAssertNotEqual(shelf.subviews.last?.layer?.backgroundColor, untinted)
        model.shelfTint.strength = 0
        XCTAssertEqual(shelf.subviews.last?.layer?.backgroundColor, untinted)
        model.shelfTint.strength = 25
        XCTAssertEqual(dot.backgroundColor, ink)
        XCTAssertEqual(icons.layer?.sublayers, layers)
        XCTAssertTrue(tile.contents as AnyObject? === image)
        model.shelfMaterial = .translucent
        icons.mouseUp(with: try click(.leftMouseUp))
        XCTAssertEqual(opened, [DockPreviewSample.messages.id])
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
            XCTAssertEqual(shelf.alphaValue, 0.67, accuracy: 0.001)
            XCTAssertNotEqual(dot.backgroundColor, ink)
        }
        model.shelfMaterial = .solid
        XCTAssertEqual(dot.backgroundColor, ink)
        XCTAssertEqual(shelf.alphaValue, 1)
        XCTAssertEqual(shown.count, 1)
        XCTAssertEqual(icons.layer?.sublayers, layers)
        XCTAssertTrue(tile.contents as AnyObject? === image)
        XCTAssertNil(host.countRefresh)
    }

    @MainActor func testScreenPrivacyStopsTheBackdropAndRequiresANewFirstFrame() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let id = ScreenGeometry.displayID(screen)
        let key = ScreenGeometry.displayKey(screen)
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let privacy = PreviewPrivacy(defaults: defaults)
        let dock = SampleDock(id: id)
        var shown = [DockWindow]()
        let host = DockController(realDock: dock, defaults: defaults, cover: dock) {
            if $0.displayID == id { shown.append($0) }
        }
        host.observeDisplayPreferences()
        host.includePrimaryScreen = true
        dock.ready(true)
        XCTAssertEqual(shown.count, 1)
        privacy.excludeApp("example.app", true)
        privacy.excludeDisplay("another-screen", true)
        XCTAssertEqual(dock.requested?.displayID, id)
        XCTAssertEqual(dock.coveredDisplay, id)
        privacy.paused = true
        XCTAssertNil(dock.requested)
        XCTAssertNil(dock.coveredDisplay)
        host.dockBoundsChanged()
        XCTAssertNil(dock.requested)
        privacy.excludeDisplay(key, true)
        privacy.paused = false
        XCTAssertNil(dock.requested)
        dock.ready(true)
        XCTAssertEqual(shown.count, 1)
        privacy.excludeDisplay(key, false)
        XCTAssertEqual(dock.requested?.displayID, id)
        XCTAssertNil(dock.coveredDisplay)
        XCTAssertEqual(shown.count, 1)
        dock.ready(true)
        XCTAssertEqual(shown.count, 2)
        privacy.excludeDisplay(key, true)
        XCTAssertNil(dock.requested)
        host.copiesHidden = true
        privacy.excludeDisplay(key, false)
        XCTAssertNil(dock.requested)
    }

    @MainActor func testHideReleasesBackdropAndReservationAndRestoreWaitsForFreshCover() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let id = ScreenGeometry.displayID(screen)
        let key = ScreenGeometry.displayKey(screen)
        let name = "DockEcho.DisplayLifecycle." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(true, forKey: "includePrimaryScreen")
        for other in NSScreen.screens.dropFirst() {
            DisplayPreferences(isEnabled: false).save(for: ScreenGeometry.displayKey(other), defaults: defaults)
        }
        let dock = SampleDock(id: id)
        var presented: [DockWindow] = []
        let controller = DockController(realDock: dock, defaults: defaults, cover: dock) { presented.append($0) }
        controller.observeDisplayPreferences()
        var profile = DisplayPreferences(orientation: .left, autohide: false, tileSize: 40)
        profile.save(for: key, defaults: defaults)
        XCTAssertEqual(dock.requested?.displayID, id)
        XCTAssertTrue(presented.isEmpty)
        dock.ready(true)
        let left = try XCTUnwrap(presented.last)
        XCTAssertEqual(controller.reservations().first?.orientation, .left)
        XCTAssertEqual(try XCTUnwrap(left.reservation).inset, 60.8, accuracy: 0.01)
        XCTAssertEqual(left.frame.minX, screen.frame.minX + 4, accuracy: 1)
        controller.copiesHidden = true
        XCTAssertNil(dock.requested)
        XCTAssertNil(dock.coveredDisplay)
        XCTAssertTrue(controller.reservations().isEmpty)
        XCTAssertEqual(DisplayPreferences.load(for: key, defaults: defaults), profile)
        profile.orientation = .right
        profile.save(for: key, defaults: defaults)
        dock.ready(true)
        XCTAssertNil(dock.requested)
        XCTAssertEqual(presented.count, 1)
        controller.copiesHidden = false
        XCTAssertEqual(dock.requested?.displayID, id)
        XCTAssertTrue(controller.reservations().isEmpty)
        dock.ready(true)
        let right = try XCTUnwrap(presented.last)
        XCTAssertFalse(left === right)
        XCTAssertEqual(right.frame.maxX, screen.frame.maxX - 4, accuracy: 1)
        XCTAssertEqual(controller.reservations().first?.orientation, .right)
        dock.ready(false)
        XCTAssertTrue(controller.reservations().isEmpty)
        dock.ready(true)
        XCTAssertEqual(controller.reservations().count, 1)
        profile.isEnabled = false
        profile.save(for: key, defaults: defaults)
        XCTAssertNil(dock.requested)
        XCTAssertNil(dock.coveredDisplay)
        XCTAssertTrue(controller.reservations().isEmpty)
        XCTAssertTrue(presented.allSatisfy { !$0.isVisible })
    }

    @MainActor func testRemovalClearsCopyImagesButNotTheNewNativeHover() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let dock = SampleDock(id: ScreenGeometry.displayID(screen))
        var copy: DockWindow?
        let controller = DockController(realDock: dock, defaults: defaults, cover: dock) {
            if $0.displayID == dock.dockDisplay { copy = $0 }
        }
        let before = NSApp.windows
        let previews = PreviewController(defaults: defaults, capture: { _, _, _ in XCTFail(); return nil })
        let panel = try XCTUnwrap(NSApp.windows.compactMap { $0 as? PreviewPanel }.first { !before.contains($0) })
        let target = HoverTarget(bundleID: "example.synthetic", anchor: .zero, screen: screen, orientation: .bottom)
        func seed() {
            let info = WindowInfo(element: AXUIElementCreateApplication(-1), windowID: 1, pid: -1,
                                  title: "样本", isMinimized: false)
            _ = panel.content.show(appName: "样本", groups: [PreviewGroup(label: "本屏", windows: [info])],
                                   placeholder: NSImage(), available: NSSize(width: 480, height: 360),
                                   mode: .thumbnails, size: .medium)
            XCTAssertFalse(panel.content.isEmpty)
        }
        controller.onHover = previews.hover
        controller.onDismissPreviews = previews.hideNow
        controller.includePrimaryScreen = true
        dock.ready(true)
        try XCTUnwrap(copy).onHover?(.app(target))
        seed()
        let menu = NSMenu()
        panel.content.menuWillOpen(menu)
        dock.ready(false)
        XCTAssertTrue(panel.content.isEmpty)
        XCTAssertFalse(panel.content.isTrackingMenu)
        dock.ready(true)
        try XCTUnwrap(copy).onHover?(.app(target))
        dock.coveredDisplay = nil // The backing has left the screen, but the copy has not been retired yet.
        controller.routeHover(.app(target)) // native Dock now owns the pending preview
        seed()
        controller.copiesHidden = true
        XCTAssertFalse(panel.content.isEmpty)
        previews.hideNow()
    }

    @MainActor func testAutomaticCopyRevealsOnlyOnItsOwnEdgeAndNeverReservesSpace() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let window = DockWindow()
        window.revealScreens = { [screen] } // 本例测试没有邻屏的右侧边缘。
        let settings = DockSettings(orientation: .right, autohide: true, autohideDelay: 0)
        let item = DockItem(id: "A", url: URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app"),
                            name: "A", isRunning: true, kind: .app)
        window.update(items: [item], settings: settings, on: screen, style: DockStyle(reduceMotion: true))
        window.autohideTick(mouse: NSPoint(x: screen.frame.minX + 1, y: screen.frame.midY))
        XCTAssertEqual(window.alphaValue, 0)
        XCTAssertTrue(window.ignoresMouseEvents)
        window.autohideTick(mouse: NSPoint(x: screen.frame.maxX - 1, y: screen.frame.midY))
        XCTAssertEqual(window.alphaValue, 1)
        XCTAssertFalse(window.ignoresMouseEvents)
        XCTAssertNil(window.reservation)
        XCTAssertFalse(window.isVisible)
    }
}
