import AppKit
import XCTest
@testable import DockEcho

final class OffscreenAreaTests: XCTestCase {
    private let primary = MoveDisplay(id: 1, key: "main",
        frame: CGRect(x: 0, y: 0, width: 1200, height: 800),
        visible: CGRect(x: 0, y: 30, width: 1200, height: 720))
    private let portrait = MoveDisplay(id: 2, key: "left",
        frame: CGRect(x: -600, y: -400, width: 600, height: 1200),
        visible: CGRect(x: -600, y: -375, width: 600, height: 1175))
    private let lost = CGRect(x: -1500, y: -500, width: 420, height: 400)

    func testNoOverlapMeansNoPositiveAreaOnAnyPhysicalScreen() throws {
        let area = try XCTUnwrap(OffscreenArea(displays: [primary, portrait], key: "main", reservations: []))
        XCTAssertEqual(area.location(of: lost), .outside)
        XCTAssertEqual(area.location(of: lost.offsetBy(dx: 480, dy: 0)), .outside) // touches an edge
        XCTAssertEqual(area.location(of: lost.offsetBy(dx: 480.01, dy: 0)), .visible)
        XCTAssertEqual(area.location(of: CGRect(x: 2, y: -399, width: 150, height: 399)), .outside) // gap
        for y: CGFloat in [-399.99, 799.99] { // menu bar / covered Dock edge still count
            let partial = CGRect(x: 10, y: y, width: 410, height: 400)
            XCTAssertEqual(area.location(of: partial), .visible)
            XCTAssertNil(area.placement(for: partial, keepSize: false))
        }
        let above = MoveDisplay(id: 2, key: "left", frame: portrait.frame.offsetBy(dx: 600, dy: -800),
                                visible: portrait.visible.offsetBy(dx: 600, dy: -800))
        let next = try XCTUnwrap(OffscreenArea(displays: [primary, above], key: "main", reservations: []))
        XCTAssertNotEqual(area, next)
        XCTAssertEqual(next.location(of: CGRect(x: 2, y: -399, width: 150, height: 399)), .visible)
    }

    func testInvalidAXValuesAndAmbiguousScreensFailClosed() throws {
        let area = try XCTUnwrap(OffscreenArea(displays: [primary], key: "main", reservations: []))
        XCTAssertEqual(area.location(of: nil), .unknown)
        let bad: [CGRect] = [.null, .infinite, .zero, CGRect(x: CGFloat.nan, y: 0, width: 100, height: 100),
            CGRect(x: -2000, y: 100, width: -1, height: 150), CGRect(x: 0, y: CGFloat.infinity, width: 2, height: 2)]
        for frame in bad {
            XCTAssertEqual(area.location(of: frame), .unknown)
            XCTAssertNil(area.placement(for: frame, keepSize: false))
            let invalid = MoveDisplay(id: 8, key: "bad", frame: frame, visible: frame)
            XCTAssertNil(OffscreenArea(displays: [primary, invalid], key: "main", reservations: []))
        }
        for list in [[], [primary, primary], [portrait, primary], [primary, MoveDisplay(
            id: 3, key: primary.key, frame: portrait.frame, visible: portrait.visible)]] {
            XCTAssertNil(OffscreenArea(displays: list, key: "main", reservations: []))
        }
        XCTAssertNil(OffscreenArea(displays: [primary], key: "missing", reservations: []))
    }

    func testCenterInsideActualUsableAreaRetainsDimensionsAndOnlyShrinksIfNeeded() throws {
        let reserve = DockReservation(screenFrame: CGRect(x: -600, y: 0, width: 600, height: 1200),
                                      visibleFrame: CGRect(x: -600, y: 0, width: 600, height: 1175),
                                      orientation: .left, inset: 60)
        let area = try XCTUnwrap(OffscreenArea(displays: [primary, portrait], key: "left", reservations: [reserve]))
        XCTAssertEqual(area.placement(for: lost, keepSize: true), CGRect(x: -480, y: 12, width: 420, height: 400))
        let large = CGRect(x: -2200, y: 20, width: 860, height: 320)
        XCTAssertNil(area.placement(for: large, keepSize: true))
        XCTAssertEqual(area.placement(for: large, keepSize: false), CGRect(x: -540, y: 52, width: 540, height: 320))
        let tiny = MoveDisplay(id: 1, key: "main", frame: primary.frame, visible: CGRect(x: 0, y: 28, width: 120, height: 88))
        let small = try XCTUnwrap(OffscreenArea(displays: [tiny], key: "main", reservations: []))
        XCTAssertNil(small.placement(for: lost, keepSize: false))
    }

    func testUnknownSourceRespectsDisconnectedExclusionsMirrorPolicyAndPresentation() throws {
        let name = "DockEcho.Offscreen.Policy." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let privacy = PreviewPrivacy(defaults: defaults) { mirrored in
            [.init(id: "main", name: "main", frame: self.primary.frame, mirrored: mirrored)]
        }
        let area = try XCTUnwrap(OffscreenArea(displays: [primary], key: "main", reservations: []))
        XCTAssertTrue(area.permits(privacy.policy(), app: "app"))
        privacy.excludeApp("app", true)
        XCTAssertFalse(area.permits(privacy.policy(), app: "app"))
        XCTAssertTrue(area.permits(privacy.policy(), app: "other"))
        privacy.excludeDisplay("unplugged", true)
        XCTAssertFalse(area.permits(privacy.policy()))
        privacy.excludeDisplay("unplugged", false)
        privacy.hideMirrors = true
        XCTAssertFalse(area.permits(privacy.policy()))
        privacy.hideMirrors = false
        privacy.paused = true
        XCTAssertFalse(area.permits(privacy.policy()))
        privacy.paused = false
        privacy.presentationProtected = true
        XCTAssertFalse(area.permits(privacy.policy()))
    }
}
