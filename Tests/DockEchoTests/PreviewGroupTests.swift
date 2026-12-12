import AppKit
import XCTest
@testable import DockEcho

final class PreviewGroupTests: XCTestCase {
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
