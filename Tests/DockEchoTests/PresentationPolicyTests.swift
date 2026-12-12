import AppKit
import XCTest
@testable import DockEcho

final class PresentationPolicyTests: XCTestCase {
    private typealias S = PrivacySample

    func testPresentationDoesNotResumeAnExistingPauseOrChangeOtherPreferences() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let privacy = PreviewPrivacy(defaults: defaults) { _ in S.screens }
        XCTAssertFalse(privacy.presentationProtected)
        XCTAssertNil(defaults.object(forKey: PreviewPrivacyKeys.presentation))
        privacy.paused = true
        defaults.set(false, forKey: "showWindowPreviews")
        var transitions = [Bool]()
        let sink = privacy.presentationChanged.sink { transitions.append($0) }
        defer { sink.cancel() }
        privacy.presentationProtected = true
        privacy.presentationProtected = true
        privacy.presentationProtected = false
        XCTAssertEqual(transitions, [true, false])
        XCTAssertTrue(privacy.paused)
        XCTAssertFalse(privacy.policy().allowsPanel(on: S.left.id))
        XCTAssertEqual(defaults.object(forKey: "showWindowPreviews") as? Bool, false)
    }

    func testPresentationBlocksBeforeDiscoveryAndInvalidatesEvenAcrossFastToggle() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var displayReads = 0
        let privacy = PreviewPrivacy(defaults: defaults) { _ in displayReads += 1; return S.screens }
        privacy.excludeDisplay(S.right.id, true)
        privacy.excludeApp(S.app, true)
        privacy.hideMirrors = true
        let saved = privacy.rules
        let pending = PreviewWork(privacy: privacy)
        let stale = pending.isCurrent()
        let staleZoom = pending.isCurrent(zoom: true)
        XCTAssertTrue(privacy.policy().allowsPanel(on: S.left.id))
        let reads = displayReads
        defaults.set(true, forKey: PreviewPrivacyKeys.presentation)
        for screen in S.screens {
            XCTAssertFalse(privacy.policy().allowsPanel(on: screen.id))
            XCTAssertFalse(privacy.policy().allowsSource(screen.frame))
        }
        XCTAssertEqual(displayReads, reads)
        XCTAssertFalse(privacy.paused)
        let reopened = PreviewPrivacy(defaults: try XCTUnwrap(UserDefaults(suiteName: suite))) { _ in S.screens }
        XCTAssertFalse(reopened.policy().allowsPanel(on: S.left.id))
        defaults.set(false, forKey: PreviewPrivacyKeys.presentation)
        XCTAssertFalse(stale())
        XCTAssertFalse(staleZoom())
        XCTAssertEqual(privacy.rules, saved)
        XCTAssertTrue(privacy.policy().allowsPanel(on: S.left.id))
        XCTAssertFalse(privacy.policy().allowsPanel(on: S.left.id, bundleID: S.app))
        XCTAssertFalse(privacy.policy().allowsSource(S.left.frame.offsetBy(dx: 1, dy: 0)))
    }
}
