import SwiftUI
import XCTest
@testable import DockEcho

final class FolderPreviewSettingsTests: XCTestCase {
    @MainActor func testNativeSwitchesAndMenuSelectionsSurviveReopeningThePage() throws {
        _ = NSApplication.shared
        let suite = "DockEcho.FolderControls." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        func page(_ preferences: FolderPreviewPreferences) -> NSWindow {
            let host = NSHostingView(rootView: FolderPreviewSettingsPage(preferences: preferences,
                pinSets: PinSetStore(defaults: preferences.defaults)).frame(width: 340))
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            return window
        }
        func descendants(_ root: NSView) -> [NSView] { [root] + root.subviews.flatMap(descendants) }
        let controller = FolderPreviewController(defaults: defaults, privacy: PreviewPrivacy(defaults: defaults))
        let window = page(controller.preferences)
        let controls = descendants(try XCTUnwrap(window.contentView))
        let switches = controls.compactMap { $0 as? NSSwitch }
        let menus = controls.compactMap { $0 as? NSPopUpButton }
        XCTAssertEqual(switches.count, 6)
        XCTAssertTrue(switches.dropFirst().allSatisfy { !$0.isEnabled })
        XCTAssertEqual(menus.count, 3)
        XCTAssertTrue(menus.allSatisfy { !$0.isEnabled })
        try XCTUnwrap(switches.first).performClick(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        XCTAssertTrue(controller.preferences.enabled)
        XCTAssertTrue(menus.prefix(2).allSatisfy(\.isEnabled))
        let scope = try XCTUnwrap(menus.last)
        XCTAssertFalse(scope.isEnabled)
        XCTAssertEqual(scope.indexOfSelectedItem, 0)
        try XCTUnwrap(menus.first?.menu).performActionForItem(at: 3)
        try XCTUnwrap(menus.dropFirst().first?.menu).performActionForItem(at: 1)
        XCTAssertFalse(try XCTUnwrap(switches.last).isEnabled, "The tray is still off")
        for toggle in switches.dropFirst().dropLast() { toggle.performClick(nil) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        XCTAssertTrue(scope.isEnabled)
        try XCTUnwrap(scope.menu).performActionForItem(at: 1)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertFalse(window.isVisible)
        window.contentView = nil
        let prefs = FolderPreviewPreferences(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        XCTAssertTrue(prefs.enabled && prefs.showHidden && prefs.previewFiles && prefs.browseSubfolders)
        XCTAssertTrue(prefs.filterCurrentLevel)
        XCTAssertEqual(prefs.filterScope, .stem)
        XCTAssertEqual(prefs.delay, 0.5)
        XCTAssertEqual(prefs.sort, .modified)
        let reopened = page(prefs)
        let saved = descendants(try XCTUnwrap(reopened.contentView))
        let toggles = saved.compactMap { $0 as? NSSwitch }
        XCTAssertEqual(toggles.map(\.state), [.on, .on, .on, .on, .on, .off])
        XCTAssertEqual(saved.compactMap { ($0 as? NSPopUpButton)?.indexOfSelectedItem }, [3, 1, 1])
        try XCTUnwrap(toggles.first).performClick(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        XCTAssertFalse(FolderPreviewPreferences(defaults: defaults).enabled)
        XCTAssertTrue(toggles.dropFirst().allSatisfy { !$0.isEnabled })
        XCTAssertTrue(FolderPreviewPreferences(defaults: defaults).previewFiles)
        XCTAssertTrue(FolderPreviewPreferences(defaults: defaults).browseSubfolders)
        XCTAssertTrue(FolderPreviewPreferences(defaults: defaults).filterCurrentLevel)
        XCTAssertEqual(FolderPreviewPreferences(defaults: defaults).filterScope, .stem)
        XCTAssertFalse(reopened.isVisible)
    }

    @MainActor func testPageUsesPersistedOptionsAndInvalidatesLivePreview() throws {
        _ = NSApplication.shared
        let suite = "DockEcho.FolderSettings." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let initial = FolderPreviewPreferences(defaults: defaults)
        XCTAssertFalse(initial.enabled)
        XCTAssertFalse(initial.showTrayButton)
        XCTAssertFalse(initial.browseSubfolders)
        XCTAssertFalse(initial.filterCurrentLevel)
        XCTAssertEqual(initial.filterScope, .fullName)
        XCTAssertFalse(initial.showHidden)
        XCTAssertFalse(initial.previewFiles)
        XCTAssertEqual(initial.sort, .added)
        XCTAssertEqual(initial.delay, 0.3)
        var changes = 0
        initial.onChange = { changes += 1 }
        let page = FolderPreviewSettingsPage(preferences: initial, pinSets: PinSetStore(defaults: defaults))
        page.preferences.enabled = true
        page.preferences.showHidden = true
        XCTAssertFalse(initial.previewFiles)
        page.preferences.previewFiles = true
        XCTAssertFalse(initial.browseSubfolders)
        page.preferences.browseSubfolders = true
        page.preferences.sort = .name
        page.preferences.delay = 0
        XCTAssertEqual(changes, 6)
        page.preferences.filterCurrentLevel = true
        page.preferences.filterScope = .stem
        XCTAssertEqual(changes, 8)

        let reopened = FolderPreviewPreferences(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        XCTAssertTrue(reopened.enabled)
        XCTAssertTrue(reopened.showHidden)
        XCTAssertTrue(reopened.previewFiles)
        reopened.previewFiles = false
        XCTAssertTrue(reopened.browseSubfolders)
        reopened.browseSubfolders = false
        XCTAssertTrue(reopened.enabled && reopened.showHidden)
        XCTAssertEqual(reopened.sort, .name)
        XCTAssertEqual(reopened.delay, 0)
        let size = NSHostingView(rootView: FolderPreviewSettingsPage(preferences: reopened,
            pinSets: PinSetStore(defaults: reopened.defaults)).frame(width: 340)).fittingSize
        XCTAssertEqual(size.width, 340)
        XCTAssertGreaterThan(size.height, 0)
        reopened.enabled = false
        defaults.set(-1, forKey: FolderPreviewDefaults.delay)
        defaults.set("invalid", forKey: FolderPreviewDefaults.sort)
        defaults.set("invalid", forKey: FolderPreviewDefaults.filterScope)
        defaults.set("invalid", forKey: FolderPreviewDefaults.showTrayButton)
        let repaired = FolderPreviewPreferences(defaults: defaults)
        XCTAssertFalse(repaired.enabled)
        XCTAssertFalse(repaired.showTrayButton)
        XCTAssertFalse(repaired.previewFiles)
        XCTAssertFalse(repaired.browseSubfolders)
        XCTAssertEqual(repaired.delay, 0.3)
        XCTAssertEqual(repaired.sort, .added)
        XCTAssertEqual(repaired.filterScope, .fullName)
    }
}
