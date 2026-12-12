import AppKit
import XCTest
@testable import DockEcho

/// Only the native bounds and arrival/loss of the first frame are simulated.
private final class SampleDock: DockMonitoring, DockCovering {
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

    @MainActor func testAutomaticCopyRevealsOnlyOnItsOwnEdgeAndNeverReservesSpace() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let window = DockWindow()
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
