import AppKit
import XCTest
@testable import DockEcho

final class PreviewPreferencesTests: XCTestCase {
    func testZoomRefreshIsLocalOptInAndInvalidatesOnlyWhenItsInputsChange() throws {
        let name = "DockEcho.ZoomRefresh." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(true, forKey: PreviewDefaults.magnify)
        let prefs = PreviewPreferences(defaults: defaults)
        let portable = PortableSetting.snapshot(defaults)
        XCTAssertFalse(prefs.refreshZoom)
        XCTAssertNil(defaults.object(forKey: "windowPreviewRefreshZoom"))
        XCTAssertEqual(prefs.zoomRefreshRate, .once)
        var invalidations = 0
        prefs.onPanelInvalidation = { invalidations += 1 }
        prefs.refreshZoom = false
        prefs.zoomRefreshRate = .once
        prefs.magnify = true
        XCTAssertEqual(invalidations, 0)
        prefs.refreshZoom = true
        prefs.zoomRefreshRate = .twice
        XCTAssertEqual(PortableSetting.snapshot(defaults), portable)
        prefs.magnify = false
        XCTAssertEqual(invalidations, 3)
        let reopened = PreviewPreferences(defaults: try XCTUnwrap(UserDefaults(suiteName: name)))
        XCTAssertFalse(reopened.magnify)
        XCTAssertTrue(reopened.refreshZoom)
        XCTAssertEqual(reopened.zoomRefreshRate, .twice)
        reopened.refreshZoom = false
        XCTAssertEqual(PreviewPreferences(defaults: defaults).zoomRefreshRate, .twice)
        defaults.set(30, forKey: "windowPreviewZoomRefreshRate")
        XCTAssertEqual(PreviewPreferences(defaults: defaults).zoomRefreshRate, .once)
    }

    func testPairRatioStaysLocalAndDoesNotOptInOrChangeSide() throws {
        let name = "DockEcho.PairRatio." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("bottom", forKey: PreviewDefaults.pairSide)
        let prefs = PreviewPreferences(defaults: defaults)
        XCTAssertEqual(prefs.pairRatio, .halves)
        XCTAssertNil(defaults.object(forKey: "windowPreviewPairRatio"))
        let portable = PortableSetting.snapshot(defaults)
        prefs.pairRatio = .currentTwoThirds
        let reopened = PreviewPreferences(defaults: try XCTUnwrap(UserDefaults(suiteName: name)))
        XCTAssertEqual(reopened.pairRatio, .currentTwoThirds)
        XCTAssertEqual(reopened.pairSide, .bottom)
        XCTAssertFalse(reopened.pairEnabled)
        XCTAssertEqual(PortableSetting.snapshot(defaults), portable)
        reopened.pairRatio = .halves
        XCTAssertEqual(PreviewPreferences(defaults: defaults).pairRatio, .halves)
        defaults.set("unknown", forKey: "windowPreviewPairRatio")
        XCTAssertEqual(PreviewPreferences(defaults: defaults).pairRatio, .halves)
    }

    func testPairUsesExistingKeysAndFallsBackToRightWithoutOptingIn() throws {
        let name = "DockEcho.PairSide." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let prefs = PreviewPreferences(defaults: defaults)
        XCTAssertFalse(prefs.pairEnabled)
        XCTAssertEqual(prefs.pairSide, .right)
        for value in ["left", "right", "top", "bottom"] {
            defaults.set(value, forKey: "windowPreviewSelectedSide")
            let reopened = PreviewPreferences(defaults: defaults)
            XCTAssertEqual(reopened.pairSide.rawValue, value)
            XCTAssertFalse(reopened.pairEnabled)
            let item = PortableSetting.side(reopened.pairSide)
            XCTAssertEqual(try JSONDecoder().decode(PortableSetting.self, from: JSONEncoder().encode(item)), item)
        }
        defaults.set("future", forKey: "windowPreviewSelectedSide")
        XCTAssertEqual(PreviewPreferences(defaults: defaults).pairSide, .right)
        XCTAssertNil(defaults.object(forKey: "windowPreviewPairEnabled"))
    }

    func testMinimizeIsOptInAndRemembersTheDisplayChoiceWhenDisabled() throws {
        let name = "DockEcho.PreviewMinimize." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(true, forKey: PreviewDefaults.originalFirst)
        let preferences = PreviewPreferences(defaults: defaults)
        XCTAssertFalse(preferences.minimizeEnabled)
        XCTAssertEqual(preferences.minimizeVisibility, .hover)
        var invalidations = 0
        preferences.onPanelInvalidation = { invalidations += 1 }
        preferences.minimizeVisibility = .hover
        preferences.minimizeEnabled = false
        XCTAssertEqual(invalidations, 0)
        preferences.minimizeEnabled = true
        preferences.minimizeVisibility = .always
        preferences.minimizeEnabled = false
        XCTAssertEqual(invalidations, 3)
        let reopened = PreviewPreferences(defaults: defaults)
        XCTAssertFalse(reopened.minimizeEnabled)
        XCTAssertEqual(reopened.minimizeVisibility, .always)
        XCTAssertTrue(reopened.originalFirst)
        defaults.set("invalid", forKey: PreviewDefaults.minimizeVisibility)
        XCTAssertEqual(PreviewPreferences(defaults: defaults).minimizeVisibility, .hover)
    }

    @MainActor func testMenuAndSettingsShareOldKeyAndReloadChoices() throws {
        _ = NSApplication.shared
        let name = "DockEcho.PreviewTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let controller = PreviewController(defaults: defaults)
        let preferences = controller.preferences
        XCTAssertTrue(controller.isEnabled)
        XCTAssertFalse(preferences.shouldShow(windowCount: 0))
        XCTAssertTrue(preferences.shouldShow(windowCount: 1))
        XCTAssertEqual(preferences.delay, 0.3)
        XCTAssertEqual(preferences.scope, .all)
        XCTAssertNil(defaults.object(forKey: PreviewDefaults.scope))
        XCTAssertEqual(preferences.mode, .automatic)
        XCTAssertEqual(preferences.size.rawValue, 220)
        XCTAssertEqual(preferences.sort, .system)
        XCTAssertFalse(preferences.magnify)
        XCTAssertFalse(preferences.useOriginalDisplay(option: false))
        XCTAssertTrue(preferences.useOriginalDisplay(option: true))

        preferences.delay = 0
        preferences.scope = .local
        preferences.mode = .list
        preferences.size = .large
        preferences.sort = .title
        preferences.skipSingle = true
        preferences.magnify = true
        preferences.originalFirst = true
        let reopened = PreviewPreferences(defaults: try XCTUnwrap(UserDefaults(suiteName: name)))
        XCTAssertEqual(reopened.delay, 0)
        XCTAssertEqual(reopened.scope, .local)
        XCTAssertEqual(reopened.mode, .list)
        XCTAssertEqual(reopened.size, .large)
        XCTAssertEqual(reopened.sort, .title)
        XCTAssertTrue(reopened.magnify)
        XCTAssertTrue(reopened.useOriginalDisplay(option: false))
        XCTAssertFalse(reopened.useOriginalDisplay(option: true))
        XCTAssertFalse(reopened.shouldShow(windowCount: 1))
        XCTAssertTrue(reopened.shouldShow(windowCount: 2))

        preferences.enabled = false
        XCTAssertFalse(controller.isEnabled)
        XCTAssertEqual(defaults.object(forKey: "showWindowPreviews") as? Bool, false)
        XCTAssertFalse(PreviewPreferences(defaults: defaults).shouldShow(windowCount: 2))
        defaults.set(-2, forKey: PreviewDefaults.delay)
        defaults.set("unknown", forKey: PreviewDefaults.scope)
        defaults.set("unknown", forKey: PreviewDefaults.mode)
        defaults.set(99999, forKey: PreviewDefaults.size)
        let repaired = PreviewPreferences(defaults: defaults)
        XCTAssertEqual(repaired.delay, 0.3)
        XCTAssertEqual(repaired.scope, .all)
        XCTAssertEqual(repaired.mode, .automatic)
        XCTAssertEqual(repaired.size, .medium)
    }
}
