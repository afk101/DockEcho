import AppKit
import Combine
import XCTest
@testable import DockEcho

enum PrivacySample {
    static let left = PreviewPrivacyDisplay(id: "display-A17D64", name: "Studio Display",
        frame: NSRect(x: -900, y: 0, width: 900, height: 600))
    static let right = PreviewPrivacyDisplay(id: "display-B86C4E", name: "Studio Display",
        frame: NSRect(x: 0, y: 0, width: 900, height: 600), mirrored: true)
    static let screens = [left, right]
    static let app = "org.dockecho.sample"
}

final class PreviewPrivacyTests: XCTestCase {
    private typealias S = PrivacySample
    private let suite = "DockEcho.PrivacyTests." + UUID().uuidString
    private lazy var defaults = UserDefaults(suiteName: suite)!
    private lazy var privacy = PreviewPrivacy(defaults: defaults) { _ in S.screens }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    func testShortcutUsesTheSameStringArrayAndImmediatelyInvalidates() {
        let key = "excludedPreviewBundleIDs"
        var changes = 0
        let token = privacy.invalidated.sink { changes += 1 }
        defer { token.cancel() }
        XCTAssertTrue(privacy.policy().allowsPanel(on: S.left.id, bundleID: S.app))
        defaults.set([S.app], forKey: key)
        XCTAssertEqual(changes, 1)
        XCTAssertFalse(privacy.policy().allowsPanel(on: S.left.id, bundleID: S.app))
        XCTAssertTrue(privacy.policy().allowsPanel(on: S.left.id))
        privacy.excludeApp(S.app, true)
        privacy.excludeApp("org.dockecho.second", true)
        XCTAssertEqual(defaults.stringArray(forKey: key), [S.app, "org.dockecho.second"])
        defaults.set([S.app, S.app, "org.dockecho.menu"], forKey: key)
        XCTAssertEqual(privacy.rules.excludedApps, [S.app, "org.dockecho.menu"])
        privacy.excludeApp(S.app, false)
        XCTAssertEqual(defaults.stringArray(forKey: key), ["org.dockecho.menu"])
        XCTAssertTrue(privacy.policy().allowsPanel(on: S.left.id, bundleID: S.app))
        XCTAssertEqual(changes, 4)
    }

    func testProtectedDisplayAppliesToDestinationAndEveryOccupiedSource() {
        privacy.excludeDisplay(S.right.id, true)
        let policy = privacy.policy()
        XCTAssertTrue(policy.allowsPanel(on: S.left.id, frame: S.left.frame))
        XCTAssertFalse(policy.allowsPanel(on: S.right.id))
        XCTAssertFalse(policy.allowsPanel(on: "disconnected"))
        XCTAssertTrue(policy.allowsSource(S.left.frame))
        XCTAssertFalse(policy.allowsSource(S.right.frame))
        let spanning = S.left.frame.offsetBy(dx: 1, dy: 0)
        XCTAssertFalse(policy.allowsSource(spanning))
        XCTAssertFalse(policy.allowsPanel(on: S.left.id, frame: spanning))
        XCTAssertFalse(policy.allowsSource(nil))
        XCTAssertFalse(policy.allowsSource(S.left.frame.offsetBy(dx: -900, dy: 0)))
        privacy.excludeDisplay(S.right.id, false)
        XCTAssertTrue(privacy.policy().allowsSource(nil))
        XCTAssertTrue(privacy.policy().allowsPanel(on: S.right.id))
    }

    func testMirroringIsOptInAndPausedStateAlsoAppliesToFolders() {
        var checks = [Bool]()
        let subject = PreviewPrivacy(defaults: defaults) { checks.append($0); return S.screens }
        XCTAssertTrue(checks.isEmpty)
        XCTAssertTrue(subject.policy().allowsPanel(on: S.right.id))
        subject.hideMirrors = true
        let policy = subject.policy()
        XCTAssertEqual(checks, [false, true])
        XCTAssertFalse(policy.allowsPanel(on: S.right.id))
        XCTAssertFalse(policy.allowsSource(S.right.frame))
        XCTAssertTrue(policy.allowsPanel(on: S.left.id))
        subject.paused = true
        XCTAssertFalse(subject.policy().allowsPanel(on: S.left.id))
        subject.paused = false
        XCTAssertTrue(subject.policy().allowsPanel(on: S.left.id))
        XCTAssertFalse(subject.policy().allowsPanel(on: S.right.id))
        XCTAssertNil(defaults.object(forKey: "showWindowPreviews"))
    }

    func testInvalidArrayIsNotOverwrittenOrTreatedAsAnEmptyAllowList() {
        defaults.set([1, 2], forKey: "excludedPreviewBundleIDs")
        privacy.excludeApp(S.app, true)
        XCTAssertTrue(privacy.rules.invalidLists)
        XCTAssertEqual(defaults.array(forKey: "excludedPreviewBundleIDs") as? [Int], [1, 2])
        XCTAssertFalse(privacy.policy().allowsPanel(on: S.left.id, bundleID: S.app))
    }

    func testDisconnectedChoiceSurvivesReopenAndReordering() throws {
        privacy.excludeDisplay(S.right.id, true)
        privacy.excludeApp(S.app, true)
        privacy.paused = true
        privacy.hideMirrors = true
        var displays = [S.left]
        let reopened = PreviewPrivacy(defaults: try XCTUnwrap(UserDefaults(suiteName: suite))) { _ in displays }
        XCTAssertEqual(privacy.rules, reopened.rules)
        XCTAssertEqual(reopened.rules.excludedDisplays, [S.right.id])
        reopened.paused = false
        reopened.hideMirrors = false
        displays = [S.right, S.left]
        XCTAssertTrue(reopened.policy().allowsPanel(on: S.left.id))
        XCTAssertFalse(reopened.policy().allowsPanel(on: S.right.id))
    }
}
