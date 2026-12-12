import AppKit
import XCTest
@testable import DockEcho

final class DragWindowCatalogTests: XCTestCase {
    private let screen = PreviewPrivacyDisplay(id: "here", name: "屏幕", frame: NSRect(x: 0, y: 0, width: 800, height: 600))
    private let app = WindowSearchApp(pid: 920, bundleID: "sample.editor", name: "草稿")
    private let windows = (901...905).map { AXUIElementCreateApplication(pid_t($0)) }

    private func context(_ rules: [String: Any] = [:]) -> WindowSearchContext {
        let name = "DockEcho.DragCatalog." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        rules.forEach { defaults.set($0.value, forKey: $0.key) }
        let other = PreviewPrivacyDisplay(id: "away", name: "屏幕", frame: screen.frame.offsetBy(dx: 800, dy: 0))
        let policy = PreviewPrivacyPolicy(rules: PreviewPrivacyRules(defaults), displays: [screen, other])
        return WindowSearchContext(policy: policy, destination: screen.id, panel: screen.frame)
    }

    func testOnlyWholeLocalWindowsAreLabelledAndSelectionNeverFollowsAnIndexOrName() {
        let local = screen.frame.insetBy(dx: 24, dy: 24)
        var frames = [local, local, local.offsetBy(dx: 800, dy: 0), local.offsetBy(dx: 30, dy: 0), local]
        var members = windows
        var labelled = [AXUIElement]()
        let access = WindowPinAccess(current: { _ in true }, windows: { _ in members },
            frame: { e, _, _ in frames[self.windows.firstIndex(of: e)!] },
            title: { labelled.append($0); return "草稿" }, minimized: { $0 == self.windows.last })
        let catalog = DragWindowCatalog(access: access)
        let lookup = context()
        let rows = catalog.read(app, in: lookup) { false }
        XCTAssertEqual(labelled, Array(windows.prefix(2)))
        XCTAssertEqual(rows.map(\.window.element), labelled)
        XCTAssertEqual(rows.map(\.window.title), ["草稿", "草稿"])
        func valid() -> Bool { catalog.valid(rows, for: app, in: lookup) { false } }
        members.reverse()
        XCTAssertTrue(valid())
        members.removeAll { $0 == windows[1] }
        XCTAssertFalse(valid())
        members = windows
        frames[1] = frames[2]
        XCTAssertFalse(valid())
    }

    func testNoReadWhenRestrictedAndNoLateTitleOrAmbiguousState() {
        let blocked = WindowPinAccess(current: { _ in true }, windows: { _ in XCTFail("不得枚举"); return nil })
        var catalog = DragWindowCatalog(access: blocked)
        for rules in [[PreviewPrivacyKeys.paused: true], [PreviewPrivacyKeys.applications: [app.bundleID]],
                      [PreviewPrivacyKeys.displays: [screen.id]]] as [[String: Any]] {
            XCTAssertTrue(catalog.read(app, in: context(rules)) { false }.isEmpty)
        }
        XCTAssertTrue(catalog.read(app, in: context()) { true }.isEmpty)
        var frame: NSRect? = screen.frame
        catalog.access.windows = { _ in [self.windows[0]] }
        catalog.access.frame = { _, _, _ in frame }
        catalog.access.minimized = { _ in nil }
        catalog.access.title = { _ in XCTFail("未知状态"); return "" }
        XCTAssertTrue(catalog.read(app, in: context()) { false }.isEmpty)
        catalog.access.minimized = { _ in false }
        catalog.access.title = { _ in frame = nil; return "迟到" }
        XCTAssertTrue(catalog.read(app, in: context()) { false }.isEmpty)
    }
}
