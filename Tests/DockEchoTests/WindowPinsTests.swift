import AppKit
import XCTest
@testable import DockEcho

final class WindowPinsTests: XCTestCase {
    private let app = WindowSearchApp(pid: 81, bundleID: "sample.editor", name: "编辑器")
    private let a = AXUIElementCreateApplication(701)
    private let b = AXUIElementCreateApplication(702)
    private let local = PreviewPrivacyDisplay(id: "left", name: "同名屏", frame: NSRect(x: 0, y: 0, width: 800, height: 600))
    private let remote = PreviewPrivacyDisplay(id: "right", name: "同名屏",
        frame: NSRect(x: 800, y: 0, width: 800, height: 600), mirrored: true)

    private func context(_ rules: [String: Any] = [:]) -> WindowSearchContext {
        let name = "DockEcho.WindowPinsTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        rules.forEach { defaults.set($0.value, forKey: $0.key) }
        let policy = PreviewPrivacyPolicy(rules: PreviewPrivacyRules(defaults), displays: [local, remote])
        return WindowSearchContext(policy: policy, destination: local.id, panel: local.frame)
    }

    func testCapacityEditRemovalAndFreshStore() throws {
        var pins = WindowPins()
        let target = WindowPin(app: app, element: b)
        XCTAssertTrue(pins.save(target, alias: "  选中\n窗口  "))
        XCTAssertEqual(pins.entries.first?.alias, "选中 窗口")
        for i in 1..<WindowPinDefaults.capacity {
            XCTAssertTrue(pins.save(WindowPin(app: app, element: AXUIElementCreateApplication(pid_t(i))), alias: ""))
        }
        XCTAssertTrue(pins.full)
        let overflow = WindowPin(app: app, element: a)
        XCTAssertFalse(pins.save(overflow, alias: "满"))
        let limit = String(repeating: "👨‍👩‍👦", count: WindowPinDefaults.aliasLimit)
        let same = WindowPin(app: app, element: AXUIElementCreateApplication(702))
        XCTAssertTrue(pins.save(same, alias: limit))
        XCTAssertFalse(pins.save(same, alias: limit + "！"))
        XCTAssertEqual(pins.entries.first?.alias, limit)
        XCTAssertEqual(pins.entries.first?.id, target.id)
        pins.remove(target.id)
        XCTAssertTrue(pins.save(overflow, alias: ""))
        pins.remove(target.id)
        XCTAssertTrue(pins.full)
        XCTAssertEqual(pins.entries.last?.id, overflow.id)
        XCTAssertTrue(WindowPins().entries.isEmpty)
    }

    func testOnlyExactWindowEvenAcrossRenameAndReorder() {
        var people = [a, b], title = "同名"
        let bounds = remote.frame
        var access = WindowPinAccess(current: { _ in true }, windows: { _ in people }, frame: { _, _, _ in bounds },
                                     title: { _ in title }, minimized: { _ in true })
        var pin = WindowPin(app: app, element: b)
        let policy = context()
        title = "已改标题"
        people.reverse()
        guard case .available(let row) = access.inspect(pin, in: policy, label: true) else { return XCTFail() }
        XCTAssertTrue(CFEqual(row.result.window.element, b))
        XCTAssertEqual(row.result.window.title, title)
        XCTAssertEqual(row.result.window.windowID, 0)
        XCTAssertTrue(row.result.window.isMinimized)
        XCTAssertEqual(row.result.source, remote.id)
        pin.alias = "别名"
        access.title = { _ in XCTFail("不需要读取标题"); return "" }
        guard case .available(let named) = access.inspect(pin, in: policy, label: true) else { return XCTFail() }
        XCTAssertEqual(named.result.window.title, "别名")
        people = [a, AXUIElementCreateApplication(703)]
        guard case .closed = access.inspect(pin, in: policy, label: true) else { return XCTFail() }
        access.windows = { _ in nil }
        guard case .unavailable = access.inspect(pin, in: policy) else { return XCTFail() }
        access.current = { _ in false }
        access.windows = { _ in XCTFail("进程已退出"); return [] }
        guard case .closed = access.inspect(pin, in: policy) else { return XCTFail() }
        XCTAssertFalse(WindowPinAccess().current(app))
    }

    func testPrivacyChecksBothEndsBeforeTitleAndAfterItReturns() {
        let pin = WindowPin(app: app, element: b)
        var frame: NSRect? = remote.frame
        let denied = { (_: AXUIElement) -> String in XCTFail("禁止泄露标题"); return "" }
        var access = WindowPinAccess(current: { _ in true }, windows: { _ in [self.b] },
            frame: { _, _, _ in frame }, title: denied, minimized: { _ in false })
        typealias K = PreviewPrivacyKeys
        func hidden(_ policy: WindowSearchContext) {
            guard case .unavailable = access.inspect(pin, in: policy, label: true) else { return XCTFail() }
        }
        hidden(context([K.paused: true]))
        hidden(context([K.applications: [app.bundleID]]))
        hidden(context([K.displays: [local.id]]))
        hidden(context([K.applications: "损坏"]))
        hidden(context([K.mirrors: true]))
        let restricted = context([K.displays: [remote.id]])
        frame = local.frame.offsetBy(dx: 1, dy: 0)
        hidden(restricted)
        frame = nil
        hidden(context())
        frame = remote.frame.offsetBy(dx: 800, dy: 0)
        hidden(context())
        frame = local.frame
        access.title = { _ in frame = self.remote.frame; return "迟到" }
        hidden(restricted)
    }
}
