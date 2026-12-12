import SwiftUI
import XCTest
@testable import DockEcho

final class FolderPreviewSettingsTests: XCTestCase {
    @MainActor func testPageUsesPersistedOptionsAndInvalidatesLivePreview() throws {
        _ = NSApplication.shared
        let suite = "DockEcho.FolderSettings." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let initial = FolderPreviewPreferences(defaults: defaults)
        XCTAssertFalse(initial.enabled)
        XCTAssertFalse(initial.showHidden)
        XCTAssertEqual(initial.sort, .added)
        XCTAssertEqual(initial.delay, 0.3)
        var changes = 0
        initial.onChange = { changes += 1 }
        let page = FolderPreviewSettingsPage(preferences: initial)
        page.preferences.enabled = true
        page.preferences.showHidden = true
        page.preferences.sort = .name
        page.preferences.delay = 0
        XCTAssertEqual(changes, 4)

        let reopened = FolderPreviewPreferences(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        XCTAssertTrue(reopened.enabled)
        XCTAssertTrue(reopened.showHidden)
        XCTAssertEqual(reopened.sort, .name)
        XCTAssertEqual(reopened.delay, 0)
        let size = NSHostingView(rootView: FolderPreviewSettingsPage(preferences: reopened).frame(width: 340)).fittingSize
        XCTAssertEqual(size.width, 340)
        XCTAssertGreaterThan(size.height, 0)
        reopened.enabled = false
        defaults.set(-1, forKey: FolderPreviewDefaults.delay)
        defaults.set("invalid", forKey: FolderPreviewDefaults.sort)
        let repaired = FolderPreviewPreferences(defaults: defaults)
        XCTAssertFalse(repaired.enabled)
        XCTAssertEqual(repaired.delay, 0.3)
        XCTAssertEqual(repaired.sort, .added)
    }
}
