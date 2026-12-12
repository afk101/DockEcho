import AppKit
import XCTest
@testable import DockEcho

@MainActor final class RunningAppsMenuTests: XCTestCase {
    func testAllRunningAppsEntryDoesNotDependOnCopiesOrPermissions() throws {
        _ = NSApplication.shared
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let settings = DockEchoSettings.isolated(f.defaults)
        let host = settings.isolatedHost().app
        defer { host.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
        settings.controller.copiesHidden = true
        let menu = host.startCommands()
        host.menuNeedsUpdate(menu)
        let root = try XCTUnwrap(menu.item(withTitle: "全部运行应用"))
        XCTAssertTrue(root.isEnabled)
        XCTAssertFalse(root.isHidden)
        let list = try XCTUnwrap(root.submenu)
        func openList() {
            // AppKit calls the delegate on open; update() alone only validates the rows.
            list.delegate?.menuNeedsUpdate?(list)
            list.update()
        }
        var received: [pid_t] = []
        var pids: [pid_t] = [5, 1, 7, 2]
        host.runningCommands = {
            pids.map { pid in
                RunningAppCommand(name: pid == 1 ? "无窗口" : pid == 2 ? "已最小化" : "编辑器", pid: pid) {
                    received.append(pid)
                }
            }
        }
        openList()
        XCTAssertEqual(list.items.count, 4)
        XCTAssertTrue(list.items.allSatisfy { $0.isEnabled && !$0.isHidden && $0.action != nil })
        let chosen = try XCTUnwrap(list.item(withTitle: "编辑器（7）"))
        pids.reverse() // A changed process order must not redirect a selection.
        list.performActionForItem(at: list.index(of: chosen))
        for title in ["无窗口", "已最小化", "编辑器（5）"] {
            let row = try XCTUnwrap(list.item(withTitle: title))
            XCTAssertEqual(row.accessibilityLabel(), title)
            list.performActionForItem(at: list.index(of: row))
        }
        XCTAssertEqual(received, [7, 1, 2, 5])
        pids = []
        openList()
        XCTAssertTrue(root.isEnabled)
        XCTAssertFalse(try XCTUnwrap(list.items.first).isEnabled)
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(chosen.action), to: chosen.target, from: chosen))
        XCTAssertEqual(received.count, 4)
        pids = [5]
        openList()
        XCTAssertEqual(list.items.map(\.title), ["编辑器"])
    }
}
