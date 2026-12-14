import AppKit
import XCTest
@testable import DockEcho

final class PreviewGroupTests: XCTestCase {
    @MainActor func testNearestScreenDoesNotCountAsOwnershipWithoutOverlap() throws {
        let screens = NSScreen.screens
        let first = try XCTUnwrap(screens.first)
        let desktop = screens.reduce(NSRect.null) { $0.union($1.frame) }
        let outside = first.frame.offsetBy(dx: desktop.maxX - first.frame.minX, dy: 0)
        XCTAssertNotNil(ScreenGeometry.screen(for: outside))
        XCTAssertNil(PreviewGroup.displayID(for: outside))
        XCTAssertNil(PreviewGroup.displayID(for: nil))
        XCTAssertEqual(PreviewGroup.displayID(for: first.frame), ScreenGeometry.displayID(first))
    }

    func testOnlyTheHoverDisplayKeepsItsOwnSameTitleAndMinimizedWindows() {
        let displays = [PreviewDisplay(id: 1, name: "同型号"), PreviewDisplay(id: 3, name: "同型号")]
        let owners: [CGWindowID: CGDirectDisplayID] = [11: 1, 12: 3, 13: 3, 14: 7]
        let windows = (11...15).map {
            WindowInfo(element: AXUIElementCreateApplication(-1), windowID: CGWindowID($0), pid: -1,
                       title: "同名文档", isMinimized: $0 == 13)
        }
        func groups(_ local: CGDirectDisplayID, scope: PreviewScope = .local) -> [PreviewGroup] {
            PreviewGroup.make(windows, local: local, sort: .system, scope: scope, displays: displays) {
                owners[$0.windowID]
            }
        }
        XCTAssertEqual(groups(1).map { $0.windows.map(\.windowID) }, [[11]])
        XCTAssertEqual(groups(3).map { $0.windows.map(\.windowID) }, [[12, 13]])
        XCTAssertTrue(groups(3).first?.windows.last?.isMinimized == true)
        XCTAssertTrue(groups(7).isEmpty, "A disconnected source is not local")
        XCTAssertFalse(PreviewScope.local.includes(0, on: 0))
        XCTAssertEqual(groups(3, scope: .all).map { $0.windows.map(\.windowID) }, [[12, 13], [11], [14, 15]])
    }

    func testLocalGroupWinsRegardlessOfOrderAndMissingWindowsRemainSelectable() {
        let displays = [PreviewDisplay(id: 9, name: "Ultra"), PreviewDisplay(id: 4, name: "内建"),
                        PreviewDisplay(id: 3, name: "Ultra")]
        let mapping: [String: CGDirectDisplayID] = ["异屏": 9, "项目 10": 4, "项目 2": 4, "最小化": 3, "已拔出": 7]
        let windows = ["异屏", "已拔出", "最小化", "项目 10", "", "项目 2"].map {
            WindowInfo(element: AXUIElementCreateApplication(getpid()), windowID: 0, pid: getpid(),
                       title: $0, isMinimized: $0 == "最小化")
        }
        let groups = PreviewGroup.make(windows, local: 4, sort: .system, displays: displays) { mapping[$0.title] }
        XCTAssertEqual(groups.map(\.label), ["本屏 · 内建", "其他屏 1 · Ultra", "其他屏 3 · Ultra", "所属屏幕未知"])
        XCTAssertEqual(groups.map { $0.windows.map(\.title) }, [["项目 10", "项目 2"], ["异屏"], ["最小化"], ["已拔出", ""]])
        XCTAssertTrue(groups[2].windows[0].isMinimized)
        let sorted = PreviewGroup.make(windows, local: 4, sort: .title, displays: displays) { mapping[$0.title] }
        XCTAssertEqual(sorted.first?.windows.map(\.title), ["项目 2", "项目 10"])
        XCTAssertEqual(sorted.flatMap(\.windows).count, windows.count)
        let switched = PreviewGroup.make(windows, local: 3, sort: .system, displays: displays) { mapping[$0.title] }
        XCTAssertEqual(switched.first?.windows.first?.title, "最小化")
    }
}
