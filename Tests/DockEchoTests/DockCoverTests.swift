import AppKit
import XCTest
@testable import DockEcho

final class DockCoverTests: XCTestCase {
    private let display = CGRect(x: 1728, y: 0, width: 1920, height: 1080)

    func testBandTracksNativeWidthWithoutChangingItsBottomEdge() throws {
        let usual = VisibleDock(displayID: 2, pid: 12, frame: CGRect(x: 1929, y: 1002, width: 1518, height: 67))
        let wider = VisibleDock(displayID: 2, pid: 12, frame: CGRect(x: 1903, y: 1002, width: 1570, height: 67))
        let settings = DockSettings()
        let normal = try XCTUnwrap(DockCoverRegion(dock: usual, display: display, settings: settings, scale: 1))
        let afterMinimizing = try XCTUnwrap(DockCoverRegion(dock: wider, display: display, settings: settings, scale: 1))
        XCTAssertEqual(normal.frame, CGRect(x: 1909, y: 994, width: 1558, height: 86))
        XCTAssertEqual(afterMinimizing.frame, CGRect(x: 1883, y: 994, width: 1610, height: 86))
        XCTAssertEqual(afterMinimizing.displayID, usual.displayID)
        XCTAssertEqual(afterMinimizing.dockPID, usual.pid)
    }

    func testBandClipsOnlyPaddingAndRejectsUntestedOrUnsafeBounds() throws {
        var settings = DockSettings()
        let edge = VisibleDock(displayID: 2, pid: 12, frame: CGRect(x: 1734, y: 1010, width: 1700, height: 65))
        let clipped = try XCTUnwrap(DockCoverRegion(dock: edge, display: display, settings: settings, scale: 1))
        XCTAssertEqual(clipped.frame.minX, display.minX)
        XCTAssertEqual(clipped.frame.maxY, display.maxY)
        XCTAssertNil(DockCoverRegion(dock: edge, display: display, settings: settings, scale: 2))

        let misplaced = VisibleDock(displayID: 2, pid: 12, frame: edge.frame.offsetBy(dx: 0, dy: -100))
        let oversize = VisibleDock(displayID: 2, pid: 12, frame: CGRect(x: 1734, y: 800, width: 1700, height: 275))
        let acrossDisplay = VisibleDock(displayID: 2, pid: 12, frame: edge.frame.offsetBy(dx: -20, dy: 0))
        for dock in [misplaced, oversize, acrossDisplay] {
            XCTAssertNil(DockCoverRegion(dock: dock, display: display, settings: settings, scale: 1))
        }
        settings.autohide = true
        XCTAssertNil(DockCoverRegion(dock: edge, display: display, settings: settings, scale: 1))
        settings.autohide = false
        settings.orientation = .left
        XCTAssertNil(DockCoverRegion(dock: edge, display: display, settings: settings, scale: 1))
    }

    func testOnlyTrialCentersTilesAtRest() throws {
        _ = NSApplication.shared
        let url = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
        let finder = DockItem(id: DockModel.appID(for: url), url: url, name: "Finder", isRunning: false, kind: .app)
        let view = IconsView(frame: CGRect(x: 0, y: 0, width: 300, height: 100))
        var settings = DockSettings()
        settings.tileSize = 48
        func midpoint(centerTiles: Bool) throws -> CGFloat {
            view.configure(items: [finder], settings: settings, centerTiles: centerTiles)
            let icon = try XCTUnwrap(view.layer?.sublayers?.first { $0.contents != nil })
            return icon.frame.midX
        }
        XCTAssertEqual(try midpoint(centerTiles: false), 139.92, accuracy: 0.01)
        XCTAssertEqual(try midpoint(centerTiles: true), 150, accuracy: 0.01)
    }
}
