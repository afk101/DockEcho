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

    func testMinimizedLastKeepsBothSectionsStableWithinEachDisplay() {
        let displays = [PreviewDisplay(id: 1, name: "同型号"), PreviewDisplay(id: 2, name: "同型号")]
        func window(_ id: CGWindowID, _ title: String, minimized: Bool = false) -> WindowInfo {
            WindowInfo(element: AXUIElementCreateApplication(-1), windowID: id, pid: -1,
                       title: title, isMinimized: minimized)
        }
        let rows = [window(13, "稿 10", minimized: true), window(23, "稿 2"),
                    window(12, "稿 10"), window(21, "稿 1", minimized: true),
                    window(14, "稿 2", minimized: true), window(22, "稿 2"),
                    window(11, "稿 2"), window(24, "稿 1", minimized: true)]
        func ids(_ sort: PreviewSort, last: Bool, scope: PreviewScope = .all) -> [[CGWindowID]] {
            PreviewGroup.make(rows, local: 2, sort: sort, scope: scope, minimizedLast: last,
                              displays: displays) { $0.windowID / 10 }.map { $0.windows.map(\.windowID) }
        }
        XCTAssertEqual(ids(.system, last: false), [[23, 21, 22, 24], [13, 12, 14, 11]])
        XCTAssertEqual(ids(.system, last: true), [[23, 22, 21, 24], [12, 11, 13, 14]])
        XCTAssertEqual(ids(.title, last: false), [[21, 24, 23, 22], [14, 11, 13, 12]])
        XCTAssertEqual(ids(.title, last: true), [[23, 22, 21, 24], [11, 12, 14, 13]])
        XCTAssertEqual(ids(.title, last: true, scope: .local), [[23, 22, 21, 24]])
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
