import AppKit
import XCTest
@testable import DockEcho

/// Stand in for a second display that keeps its own copy when the native backdrop disappears.
private final class PresentationDock: DockMonitoring, DockCovering {
    var visibleDock: VisibleDock? { nil }
    var dockDisplay: CGDirectDisplayID? { nil }
    var onVisibilityChange: (() -> Void)?
    var coveredDisplay: CGDirectDisplayID? { CGMainDisplayID() }
    var diagnostics: String { "test" }
    var reads = 0
    func badgeLabels() -> [String: String] { reads += 1; return ["Notes": "731"] }
    func trackBounds(_ enabled: Bool) {}
    func update(_ region: DockCoverRegion?) { XCTAssertNil(region) }
}

@MainActor final class PresentationCopyTests: XCTestCase {
    func testRedactLayersAndStopFetchingOnSurvivingCopy() async throws {
        _ = NSApplication.shared
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let key = ScreenGeometry.displayKey(screen)
        let privacy = PreviewPrivacy(defaults: defaults)
        let dock = PresentationDock()
        defaults.set(true, forKey: FileTrayConstants.enabledKey)
        defaults.set(true, forKey: WindowPinDefaults.enabled)
        DockAppearance(showsWindowCounts: true).save(defaults: defaults)
        var copy: DockWindow?
        let host = DockController(realDock: dock, defaults: defaults, cover: dock, privacy: privacy) {
            if $0.displayID == CGMainDisplayID() { copy = $0 }
        }
        defer { host.copiesHidden = true }
        let app = DockItem(id: "Notes", url: TrashMenuConstants.finderURL, name: "笔记", isRunning: true, kind: .app)
        let folder = DockItem(id: "secret", url: URL(fileURLWithPath: "/sample/私人-731"),
                              name: "私人-731", isRunning: false, kind: .folder)
        var items = [app, folder, try XCTUnwrap(DockModel.fileTrayItem(defaults: defaults))]
        XCTAssertTrue(DockModel.syncWindowPins(in: &items, defaults: defaults))
        let counts = RunningSample.read([RunningSample.row(90)], displays: [])
        host.readWindows = { _, _, _ in counts }
        host.applyDockSnapshot(DockSettings(), items: items)
        await host.countRefresh?.value
        let window = try XCTUnwrap(copy)
        let icons = try XCTUnwrap((window.contentView as? DockRootView)?.icons)
        func iconPixels() throws -> Data {
            let image = try XCTUnwrap(icons.layer?.sublayers?.compactMap { $0.contents }.first)
            return try XCTUnwrap(NSBitmapImageRep(cgImage: image as! CGImage).representation(using: .png, properties: [:]))
        }
        let plain = try iconPixels()
        host.refreshBadges()
        XCTAssertEqual(dock.reads, 1)
        XCTAssertNotEqual(try iconPixels(), plain)
        XCTAssertEqual(icons.windowCounts, ["Notes": 1])
        XCTAssertEqual(icons.items, items)
        let started = expectation(description: "pre-presentation read started")
        let resume = DispatchSemaphore(value: 0)
        let old = RunningSample.read([RunningSample.row(90), RunningSample.row(400)], displays: [])
        host.readWindows = { _, _, _ in
            started.fulfill()
            XCTAssertEqual(resume.wait(timeout: .now() + 3), .success)
            return old
        }
        host.refreshWindowCounts()
        let stale = try XCTUnwrap(host.countRefresh)
        await fulfillment(of: [started], timeout: 1)
        host.readWindows = { _, _, _ in XCTFail("protected sample"); return nil }
        privacy.presentationProtected = true
        XCTAssertTrue(stale.isCancelled)
        XCTAssertEqual(icons.items, [app])
        XCTAssertEqual(window.items, [app])
        XCTAssertTrue(icons.windowCounts.isEmpty)
        XCTAssertEqual(try iconPixels(), plain)
        host.refreshBadges()
        host.refreshWindowCounts()
        window.updateBadges(["Notes": "999"])
        window.updateWindowCounts(["Notes": 98])
        host.applyDockSnapshot(DockSettings(), items: items)
        XCTAssertEqual(dock.reads, 1)
        XCTAssertNil(host.countRefresh)
        XCTAssertTrue(icons.windowCounts.isEmpty)
        XCTAssertEqual(try iconPixels(), plain)
        XCTAssertFalse(icons.hovering)
        XCTAssertEqual(icons.items, [app])
        _ = DockModel.items(settings: DockSettings(), urls: [], runningIDs: [], defaults: defaults) { key in
            XCTAssertNotEqual(key, "persistent-others")
            return []
        }
        host.readWindows = { _, _, _ in counts }
        privacy.presentationProtected = false
        XCTAssertEqual(icons.items, items)
        XCTAssertEqual(try iconPixels(), plain)
        XCTAssertFalse(icons.hovering)
        await host.countRefresh?.value
        resume.signal()
        await stale.value
        XCTAssertEqual(icons.windowCounts, ["Notes": 1])
        host.refreshBadges()
        XCTAssertEqual(dock.reads, 2)
        XCTAssertNotEqual(try iconPixels(), plain)
        XCTAssertFalse(window.isVisible)
        XCTAssertTrue(DockAppearance.load(defaults: defaults).showsWindowCounts)
        XCTAssertTrue(privacy.policy().allowsPanel(on: key))
    }
}
