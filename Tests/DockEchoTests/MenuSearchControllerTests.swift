import AppKit
import Carbon.HIToolbox
import XCTest
@testable import DockEcho

@MainActor
final class MenuSearchControllerTests: XCTestCase {
    func testOptInIdentityAccessAndRestrictedDisplaysBeforeReads() throws {
        let host = try MenuHost()
        defer { host.stop() }
        let search = host.search
        search.read = { _, _ in XCTFail("No enumeration"); return .unreadable }
        XCTAssertFalse(host.f.defaults.menuSearchEnabled)
        search.showFrontmost(on: host.screen)
        XCTAssertNil(search.panel)
        host.enable()
        for app in [WindowSearchApp(pid: 19, bundleID: MenuSearchDefaults.dockEcho, name: "副本"),
                    WindowSearchApp(pid: getpid(), bundleID: "org.self", name: "自身"),
                    WindowSearchApp(pid: 0, bundleID: "org.bad", name: "未知")] {
            search.frontmost = { app }
            search.showFrontmost(on: host.screen)
            XCTAssertNil(search.panel)
        }
        let target = host.a
        search.frontmost = { target }
        host.privacy.excludeApp(target.bundleID, true)
        search.showFrontmost(on: host.screen)
        XCTAssertNil(search.panel)
        host.privacy.excludeApp(target.bundleID, false)
        host.privacy.excludeDisplay("remote", true)
        search.showFrontmost(on: host.screen)
        XCTAssertNil(search.panel)
        host.privacy.excludeDisplay("remote", false)
        host.privacy.hideMirrors = true
        search.showFrontmost(on: host.screen)
        XCTAssertNil(search.panel)
        host.privacy.hideMirrors = false
        host.access = false
        search.showFrontmost(on: host.screen)
        let panel = try XCTUnwrap(search.panel)
        XCTAssertTrue(panel.empty.stringValue.contains("辅助功能"))
        host.access = true
        try host.wait { search.panel == nil }
        XCTAssertEqual(panel.scope.stringValue, "")
    }

    func testInvalidationScrubsRowsAndCopyCallbacksAndNeverRestoresContent() throws {
        let host = try MenuHost()
        defer { host.stop() }
        host.enable()
        let search = host.search
        for event in ["pause", "application", "screen", "presentation", "disable", "space", "switch",
                      "permission", "exit", "close", "escape"] {
            search.showFrontmost(on: host.screen)
            let panel = try host.loaded()
            try panel.type("文件")
            XCTAssertEqual(panel.filtered.count, 1)
            let stale = try XCTUnwrap(panel.copyShortcut)
            switch event {
            case "pause": host.privacy.paused = true
            case "application": host.privacy.excludeApp(host.a.bundleID, true)
            case "screen": host.privacy.excludeDisplay(host.local.id, true)
            case "presentation": host.privacy.presentationProtected = true
            case "disable": host.enable(false)
            case "space": host.f.center.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
            case "switch": host.f.center.post(name: NSWorkspace.didActivateApplicationNotification, object: nil)
            case "permission":
                host.access = false
                try host.wait { search.panel == nil }
            case "exit":
                host.alive = false
                try host.wait { search.panel == nil }
            case "close": panel.close()
            default: try panel.press(kVK_Escape)
            }
            XCTAssertNil(search.panel, event)
            XCTAssertTrue(panel.filtered.isEmpty, event)
            XCTAssertEqual(panel.table.numberOfRows, 0)
            XCTAssertEqual(panel.query.stringValue, "")
            XCTAssertEqual(panel.scope.stringValue, "")
            host.privacy.paused = false
            host.privacy.excludeApp(host.a.bundleID, false)
            host.privacy.excludeDisplay(host.local.id, false)
            host.privacy.presentationProtected = false
            host.enable()
            host.access = true
            host.alive = true
            XCTAssertFalse(stale("不应复制"))
            XCTAssertNil(search.panel)
        }
        XCTAssertNil(host.board.string(forType: .string))
    }

    func testSwitchWhileBlockedCancelsFirstAndAcceptsOnlyNewTarget() throws {
        let host = try MenuHost()
        defer { host.stop() }
        host.enable()
        let search = host.search
        let began = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0)
        let a = host.a, b = host.b
        search.read = { app, operation in
            XCTAssertFalse(Thread.isMainThread)
            if app.pid == a.pid {
                began.signal()
                XCTAssertEqual(resume.wait(timeout: .now() + 2), .success)
                XCTAssertTrue(operation.isCancelled)
            }
            return .commands([MenuCommand(parents: ["文件"], name: app.name, shortcut: "⌘E", enabled: true)], partial: false)
        }
        search.showFrontmost(on: host.screen)
        let old = try XCTUnwrap(search.panel)
        XCTAssertEqual(began.wait(timeout: .now() + 1), .success)
        try old.type("旧搜索")
        host.privacy.presentationProtected = true
        XCTAssertNil(search.panel)
        host.privacy.presentationProtected = false
        search.frontmost = { b }
        search.showFrontmost(on: host.screen)
        resume.signal()
        let next = try host.loaded()
        XCTAssertEqual(next.filtered.map(\.name), [b.name])
        XCTAssertTrue(old.filtered.isEmpty && old.query.stringValue.isEmpty)
        search.frontmost = { a }
        search.showFrontmost(on: host.screen)
        XCTAssertTrue(next.filtered.isEmpty)
        search.dismiss()
        resume.signal()
    }

    func testTimeoutCancelsUnresponsiveWorkerWithoutShowingLateLabels() throws {
        let host = try MenuHost()
        defer { host.stop() }
        host.enable()
        let resume = DispatchSemaphore(value: 0), returned = DispatchSemaphore(value: 0)
        host.search.read = { _, operation in
            XCTAssertEqual(resume.wait(timeout: .now() + 4), .success)
            XCTAssertTrue(operation.isCancelled)
            returned.signal()
            return .commands([MenuCommand(parents: ["文件"], name: "过期", shortcut: nil, enabled: nil)], partial: true)
        }
        host.search.showFrontmost(on: host.screen)
        let panel = try XCTUnwrap(host.search.panel)
        try host.wait(limit: MenuSearchLimits.wait + 0.8) { !panel.loading }
        XCTAssertTrue(panel.empty.stringValue.contains("超时"))
        resume.signal()
        XCTAssertEqual(returned.wait(timeout: .now() + 1), .success)
        RunLoop.main.run(until: Date().addingTimeInterval(0.04))
        XCTAssertTrue(panel.filtered.isEmpty && panel.empty.stringValue.contains("超时"))
    }
}

@MainActor
final class MenuHost {
    let f = ShortcutFixture()
    let a = WindowSearchApp(pid: 31, bundleID: "org.example.a", name: "绘图甲")
    let b = WindowSearchApp(pid: 32, bundleID: "org.example.b", name: "绘图乙")
    let board = NSPasteboard.withUniqueName()
    let screen: NSScreen
    let local: PreviewPrivacyDisplay
    let privacy: PreviewPrivacy
    let search: MenuSearchController
    var access = true
    var alive = true

    init(nativeReader: Bool = false) throws {
        _ = NSApplication.shared
        screen = try XCTUnwrap(NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) })
        local = PreviewPrivacyDisplay(id: ScreenGeometry.displayKey(screen), name: "本屏", frame: screen.frame)
        let remote = PreviewPrivacyDisplay(id: "remote", name: "外接", frame: screen.frame.offsetBy(dx: screen.frame.width, dy: 0),
                                           mirrored: true)
        privacy = PreviewPrivacy(defaults: f.defaults) { [local] _ in [local, remote] }
        search = MenuSearchController(defaults: f.defaults, privacy: privacy)
        search.workspace = f.center
        search.frontmost = { [a] in a }
        search.current = { [weak self] _ in self?.alive == true }
        search.hasAccess = { [weak self] in self?.access == true }
        search.present = { panel in panel.contentView?.layoutSubtreeIfNeeded(); XCTAssertFalse(panel.isVisible) }
        search.pasteboard = { [board] in board }
        guard !nativeReader else { return }
        search.read = { app, _ in
            .commands([MenuCommand(parents: ["文件"], name: app.name, shortcut: "⌘E", enabled: true)], partial: false)
        }
    }

    func enable(_ enabled: Bool = true) { f.defaults.set(enabled, forKey: MenuSearchDefaults.enabled) }

    func wait(limit: TimeInterval = 1.5, _ condition: () -> Bool) throws {
        let end = Date().addingTimeInterval(limit)
        while !condition() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(condition())
    }

    func loaded() throws -> MenuSearchPanel {
        let panel = try XCTUnwrap(search.panel)
        try wait { !panel.loading }
        XCTAssertTrue(panel === search.panel)
        return panel
    }

    func stop() {
        search.dismiss()
        board.releaseGlobally()
        f.cleanUp()
    }
}
