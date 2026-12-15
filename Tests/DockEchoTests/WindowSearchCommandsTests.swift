import AppKit
import Carbon.HIToolbox
import XCTest
@testable import DockEcho

@MainActor
final class WindowSearchCommandsTests: XCTestCase {
    func testMenuIsAvailableWithoutAChordOnlyWhenEnabled() throws {
        _ = NSApplication.shared
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let settings = DockEchoSettings.isolated(f.defaults)
        let host = settings.isolatedHost().app
        defer { host.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
        let menu = host.startCommands()
        let item = try XCTUnwrap(menu.item(withTitle: WindowSearchDefaults.menuTitle))
        XCTAssertTrue(item.isHidden)
        f.defaults.set(true, forKey: WindowSearchDefaults.enabled)
        XCTAssertFalse(item.isHidden)
        XCTAssertTrue(settings.system.shortcuts.choices.isEmpty)
        f.defaults.set(false, forKey: WindowSearchDefaults.enabled)
        XCTAssertTrue(item.isHidden)
    }

    func testMenuAndHotkeyReachTheSamePanelAndRetainAXSelection() throws {
        let host = try SearchHost()
        defer { host.stop() }
        let first = AXUIElementCreateApplication(310)
        let other = AXUIElementCreateApplication(311)
        let second = AXUIElementCreateApplication(312)
        let local = host.local.frame, remote = host.remote.frame
        host.start(WindowSearchCatalog(windows: { pid in
            XCTAssertFalse(Thread.isMainThread)
            return pid == 31 ? [first, other] : [second]
        }, frame: { window, _, _ in CFEqual(window, other) ? remote : local },
        minimized: { CFEqual($0, other) }, title: { _ in "同名项目" }))
        try host.click()
        let panel = try host.loaded()
        XCTAssertEqual(panel.table.numberOfRows, 3)
        try panel.typeSearch("同名")
        XCTAssertEqual(panel.table.numberOfRows, 3)
        try panel.typeSearch("编辑器 同名")
        XCTAssertEqual(panel.table.numberOfRows, 2)
        try panel.pressSearchKey(kVK_DownArrow)
        try panel.pressSearchKey(kVK_Return)
        try host.wait { host.search.panel == nil }
        XCTAssertEqual(host.focused.count, 1)
        let chosen = try XCTUnwrap(host.focused.first)
        XCTAssertTrue(CFEqual(chosen.element, other))
        XCTAssertTrue(chosen.isMinimized)
        XCTAssertEqual(chosen.windowID, 0)
        XCTAssertEqual(panel.table.numberOfRows, 0)
        XCTAssertTrue(panel.query.stringValue.isEmpty)
        host.f.defaults.set(true, forKey: WindowSearchDefaults.frontOnly)
        let key = try host.record()
        key()
        let front = try host.loaded()
        XCTAssertTrue(front !== panel)
        XCTAssertEqual(front.table.numberOfRows, 1)
        XCTAssertTrue(try XCTUnwrap(front.all.first).window.pid == 32)
        XCTAssertEqual(host.scopes, [false, true])
        try front.pressSearchKey(kVK_Escape)
        XCTAssertNil(host.search.panel)
        XCTAssertEqual(host.focused.count, 1)
    }

    func testMenuFiltersLateWindowsAndOpensOnlyTheLocalMinimizedTwinThenHotkeyResets() throws {
        let host = try SearchHost()
        defer { host.stop() }
        let other = AXUIElementCreateApplication(310), normal = AXUIElementCreateApplication(311)
        let target = AXUIElementCreateApplication(312), late = AXUIElementCreateApplication(320)
        let local = host.local.frame, remote = host.remote.frame
        let resume = DispatchSemaphore(value: 0)
        host.start(WindowSearchCatalog(windows: { pid in
            if pid == 31 { return [other, normal, target] }
            XCTAssertEqual(resume.wait(timeout: .now() + 3), .success)
            return [late]
        }, frame: { window, _, _ in CFEqual(window, other) || CFEqual(window, late) ? remote : local },
        minimized: { CFEqual($0, target) || CFEqual($0, late) },
        title: { CFEqual($0, normal) ? "草稿" : "同名项目" }))
        try host.click()
        let panel = try XCTUnwrap(host.search.panel)
        try host.wait { panel.table.numberOfRows == 3 }
        XCTAssertTrue(panel.loading)
        panel.localOnly.performClick(nil)
        XCTAssertEqual(panel.table.numberOfRows, 2)
        try panel.typeSearch("草稿")
        XCTAssertEqual(panel.table.numberOfRows, 1)
        try panel.pressSearchKey(kVK_ANSI_2)
        XCTAssertEqual(panel.table.numberOfRows, 0)
        XCTAssertEqual(panel.table.selectedRow, -1)
        try panel.pressSearchKey(kVK_Return)
        try panel.typeSearch("同名")
        resume.signal()
        try host.wait { !panel.loading }
        XCTAssertTrue(host.focused.isEmpty)
        XCTAssertEqual(panel.all.count, 4)
        XCTAssertEqual(panel.table.numberOfRows, 1)
        try panel.pressSearchKey(kVK_Return)
        try host.wait { host.search.panel == nil }
        XCTAssertEqual(host.focused.count, 1)
        let chosen = try XCTUnwrap(host.focused.first)
        XCTAssertTrue(CFEqual(chosen.element, target))
        XCTAssertTrue(chosen.isMinimized)

        host.f.defaults.set(true, forKey: WindowSearchDefaults.frontOnly)
        resume.signal()
        try host.record()()
        let next = try host.loaded()
        XCTAssertEqual(next.localOnly.state, .off)
        XCTAssertEqual(next.minimizedOnly.state, .off)
        XCTAssertTrue(next.query.stringValue.isEmpty)
        XCTAssertEqual(next.all.map(\.window.pid), [32])
        XCTAssertEqual(next.table.numberOfRows, 1)
        try next.pressSearchKey(kVK_Escape)
        XCTAssertNil(host.search.panel)
    }

    func testReopeningUsesIndependentRankingAndHighlightPreferencesWithoutChangingCandidates() throws {
        let host = try SearchHost()
        defer { host.stop() }
        host.f.defaults.set(true, forKey: WindowSearchDefaults.frontOnly)
        let local = host.local.frame, remote = host.remote.frame
        let a = AXUIElementCreateApplication(310), b = AXUIElementCreateApplication(311)
        let c = AXUIElementCreateApplication(312), other = AXUIElementCreateApplication(313)
        host.start(WindowSearchCatalog(windows: { _ in [a, b, c, other] },
            frame: { window, _, _ in CFEqual(window, b) ? remote : local },
            minimized: { CFEqual($0, b) || CFEqual($0, c) }, title: {
                if CFEqual($0, a) { return "历史订单页" }
                if CFEqual($0, b) { return "订单列表" }
                return CFEqual($0, c) ? "订单" : "无关"
            }))
        let raw = ["历史订单页", "订单列表", "订单"]
        for (rank, highlight) in [(false, false), (true, false), (false, true), (true, true)] {
            host.f.defaults.set(rank, forKey: WindowSearchDefaults.rankMatches)
            host.f.defaults.set(highlight, forKey: WindowSearchDefaults.highlightMatches)
            try host.click()
            let panel = try host.loaded()
            try panel.typeSearch("订单")
            XCTAssertEqual(panel.table.numberOfRows, raw.count)
            for (row, title) in (rank ? Array(raw.reversed()) : raw).enumerated() {
                let cell = panel.tableView(panel.table, viewFor: nil, row: row) as? NSTableCellView
                let text = try XCTUnwrap(cell?.textField?.attributedStringValue)
                XCTAssertEqual(text.string, title)
                let hit = (title as NSString).range(of: "订单")
                XCTAssertEqual(text.attribute(.backgroundColor, at: hit.location, effectiveRange: nil) != nil, highlight)
            }
            try panel.pressSearchKey(kVK_ANSI_2)
            XCTAssertEqual(panel.table.numberOfRows, 2)
            try panel.pressSearchKey(kVK_ANSI_1)
            XCTAssertEqual(panel.table.numberOfRows, 1)
            try panel.pressSearchKey(kVK_Return)
            try host.wait { host.search.panel == nil }
            XCTAssertTrue(CFEqual(try XCTUnwrap(host.focused.last).element, c))
        }
        XCTAssertEqual(host.focused.count, 4)
    }

    func testBetterMatchDuringReturnValidationCannotCancelOrRetargetTheAction() throws {
        for manual in [false, true] {
            let host = try SearchHost()
            defer { host.stop() }
            let a = AXUIElementCreateApplication(310), b = AXUIElementCreateApplication(311)
            let late = AXUIElementCreateApplication(320)
            let validate = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0)
            let deliver = DispatchSemaphore(value: 0)
            let local = host.local.frame
            var listed = false
            host.start(WindowSearchCatalog(windows: { pid in
                if pid == 32 {
                    XCTAssertEqual(deliver.wait(timeout: .now() + 3), .success)
                    return [late]
                }
                if listed {
                    validate.signal()
                    XCTAssertEqual(resume.wait(timeout: .now() + 3), .success)
                    return [b, a]
                }
                listed = true
                return [a, b]
            }, frame: { _, _, _ in local }, minimized: { _ in false },
            title: { CFEqual($0, late) ? "订单" : "订单列表" }))
            try host.click()
            let panel = try XCTUnwrap(host.search.panel)
            try panel.typeSearch("订单")
            try host.wait { panel.table.numberOfRows == 2 }
            if manual { try panel.pressSearchKey(kVK_DownArrow) }
            try panel.pressSearchKey(kVK_Return)
            XCTAssertEqual(validate.wait(timeout: .now() + 1), .success)
            let revision = panel.revision
            deliver.signal()
            try host.wait { !panel.loading }
            XCTAssertEqual(panel.table.numberOfRows, 3)
            XCTAssertEqual(panel.revision, revision)
            resume.signal()
            try host.wait { host.search.panel == nil }
            XCTAssertEqual(host.focused.count, 1)
            XCTAssertTrue(CFEqual(try XCTUnwrap(host.focused.first).element, manual ? b : a))
        }
    }

    func testBackgroundHandoffKeepsKeyboardUntilExactMemberIsRecheckedAndNeverReopensOrSubstitutes() throws {
        for change in ["none", "closed", "source", "edited", "cancelled", "protected", "rejected"] {
            let host = try SearchHost()
            defer { host.stop() }
            let first = AXUIElementCreateApplication(310), chosen = AXUIElementCreateApplication(311)
            let local = host.local.frame, remote = host.remote.frame
            let lock = NSLock()
            var prepared = false
            host.f.defaults.set(true, forKey: WindowSearchDefaults.frontOnly)
            host.start(WindowSearchCatalog(windows: { _ in
                lock.withLock { prepared && change == "closed" ? [first] : [first, chosen] }
            }, frame: { _, _, _ in
                lock.withLock { prepared && change == "source" ? remote : local }
            }, minimized: { _ in false }, title: { _ in "订单" }))
            host.search.needsHandoff = { _ in true }
            host.search.restore = { _ in false }
            host.search.windowID = { CFEqual($0, chosen) ? 42 : 41 }
            try host.click()
            let panel = try host.loaded()
            try panel.typeSearch("订单")
            try panel.pressSearchKey(kVK_DownArrow)
            var activations = 0
            host.search.prepare = { [unowned host] element in
                XCTAssertTrue(CFEqual(element, chosen))
                XCTAssertTrue(host.search.panel === panel && panel.editingQuery)
                lock.withLock { prepared = true }
                switch change {
                case "edited": try? panel.typeSearch("改词")
                case "cancelled": try? panel.pressSearchKey(kVK_Escape)
                case "protected": host.privacy.presentationProtected = true
                default: break
                }
                return change != "rejected"
            }
            host.search.activate = { [unowned host] pair in
                XCTAssertTrue(host.search.panel === panel)
                XCTAssertTrue(CFEqual(pair.target.element, chosen))
                XCTAssertEqual(pair.target.windowID, 42)
                activations += 1
                return true
            }
            try panel.pressSearchKey(kVK_Return)
            try host.wait { lock.withLock { prepared } }
            if change == "edited" {
                RunLoop.main.run(until: Date().addingTimeInterval(0.1))
                XCTAssertTrue(host.search.panel === panel)
            } else {
                try host.wait { host.search.panel == nil }
            }
            XCTAssertEqual(activations, change == "none" ? 1 : 0, change)
            XCTAssertTrue(host.focused.isEmpty)
        }
    }

    func testSearchWaitsForTheSelectedMemberToRestoreBeforeRaisingOrActivating() throws {
        for closes in [false, true] {
            let host = try SearchHost()
            defer { host.stop() }
            let other = AXUIElementCreateApplication(410), chosen = AXUIElementCreateApplication(411)
            let local = host.local.frame
            let lock = NSLock()
            var requested = false, restored = false
            host.f.defaults.set(true, forKey: WindowSearchDefaults.frontOnly)
            host.start(WindowSearchCatalog(windows: { _ in
                lock.withLock { restored && closes ? [other] : [other, chosen] }
            }, frame: { _, _, _ in local }, minimized: { element in
                lock.withLock {
                    guard CFEqual(chosen, element) else { return false }
                    let minimized = !restored
                    if requested { restored = true }
                    return minimized
                }
            }, title: { _ in "订单" }))
            host.search.needsHandoff = { _ in true }
            host.search.windowID = { _ in 42 }
            var actions = [String]()
            host.search.restore = { window in
                XCTAssertTrue(CFEqual(window.element, chosen))
                actions.append("restore")
                lock.withLock { requested = true }
                return true
            }
            host.search.prepare = { element in
                XCTAssertTrue(CFEqual(element, chosen))
                XCTAssertTrue(lock.withLock { restored })
                actions.append("raise")
                return true
            }
            host.search.activate = { _ in actions.append("activate"); return true }
            try host.click()
            let panel = try host.loaded()
            try panel.pressSearchKey(kVK_DownArrow)
            try panel.pressSearchKey(kVK_Return)
            try host.wait { host.search.panel == nil }
            XCTAssertEqual(actions, closes ? ["restore"] : ["restore", "raise", "activate"])
            XCTAssertTrue(host.focused.isEmpty)
        }
    }

    func testPausedExcludedOrDisabledPanelCannotReviveSlowTitlesAcrossReopen() throws {
        for cause in ["pause", "exclude", "disable", "presentation"] {
            let host = try SearchHost()
            defer { host.stop() }
            let blocked = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0)
            let returned = DispatchSemaphore(value: 0)
            let fast = AXUIElementCreateApplication(32)
            let local = host.local.frame
            host.start(WindowSearchCatalog(windows: { [AXUIElementCreateApplication($0)] },
                frame: { _, _, _ in local }, minimized: { _ in false }, title: { element in
                    if CFEqual(element, fast) { return "日程" }
                    blocked.signal()
                    XCTAssertEqual(resume.wait(timeout: .now() + 2), .success)
                    returned.signal()
                    return "迟到的标题"
                }))
            let key = try host.record()
            key()
            let first = try XCTUnwrap(host.search.panel)
            try host.wait { first.table.numberOfRows == 1 }
            XCTAssertEqual(blocked.wait(timeout: .now() + 1), .success)
            XCTAssertTrue(first.loading)
            try first.typeSearch("日程")
            XCTAssertEqual(first.table.numberOfRows, 1)
            switch cause {
            case "presentation":
                host.privacy.presentationProtected = true
                XCTAssertTrue(host.item.isHidden)
                XCTAssertNil(host.f.registrar.callbacks[host.f.first])
                key()
            case "pause": host.privacy.paused = true
            case "exclude": host.privacy.excludeApp("org.sample.editor", true)
            default:
                host.f.defaults.set(false, forKey: WindowSearchDefaults.enabled)
                XCTAssertNil(host.f.registrar.callbacks[host.f.first])
                XCTAssertTrue(host.item.isHidden)
                key()
            }
            XCTAssertNil(host.search.panel)
            XCTAssertTrue(first.query.stringValue.isEmpty)
            XCTAssertEqual(first.table.numberOfRows, 0)
            host.f.defaults.set(true, forKey: WindowSearchDefaults.frontOnly)
            host.privacy.presentationProtected = false
            host.privacy.paused = false
            host.privacy.excludeApp("org.sample.editor", false)
            host.f.defaults.set(true, forKey: WindowSearchDefaults.enabled)
            try host.click()
            let next = try host.loaded()
            resume.signal()
            XCTAssertEqual(returned.wait(timeout: .now() + 1), .success)
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            XCTAssertTrue(next === host.search.panel)
            XCTAssertEqual(next.all.map(\.window.title), ["日程"])
            XCTAssertTrue(first.all.isEmpty)
            XCTAssertTrue(host.focused.isEmpty)
        }
    }

    func testAccessAndDestinationDeniedWithoutEnumeration() throws {
        let host = try SearchHost()
        defer { host.stop() }
        host.start(WindowSearchCatalog(windows: { _ in XCTFail("no enumeration"); return [] }))
        host.authorized = false
        try host.click()
        XCTAssertEqual(host.explanations, 1)
        XCTAssertNil(host.search.panel)
        host.authorized = true
        host.privacy.excludeDisplay(host.local.id, true)
        try host.click()
        host.privacy.excludeDisplay(host.local.id, false)
        host.privacy.paused = true
        try host.click()
        host.privacy.paused = false
        let key = try host.record()
        host.f.display = .max
        key()
        XCTAssertTrue(host.scopes.isEmpty)
        XCTAssertNil(host.search.panel)
        XCTAssertEqual(host.explanations, 1)
    }

    func testClosedSelectedElementDoesNotRedirectToSameNameAndPrivacyCancelsValidation() throws {
        for closed in [true, false] {
            let host = try SearchHost()
            defer { host.stop() }
            let a = AXUIElementCreateApplication(102), b = AXUIElementCreateApplication(103)
            let local = host.local.frame
            let validating = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0)
            var listed = false
            host.f.defaults.set(true, forKey: WindowSearchDefaults.frontOnly)
            host.start(WindowSearchCatalog(windows: { _ in
                if !listed { listed = true; return [a, b] }
                validating.signal()
                XCTAssertEqual(resume.wait(timeout: .now() + 2), .success)
                return closed ? [a] : [a, b]
            }, frame: { _, _, _ in local }, minimized: { _ in false }, title: { _ in "完全同名" }))
            try host.click()
            let panel = try host.loaded()
            try panel.pressSearchKey(kVK_DownArrow)
            try panel.pressSearchKey(kVK_Return)
            XCTAssertEqual(validating.wait(timeout: .now() + 1), .success)
            if !closed { host.privacy.paused = true }
            resume.signal()
            try host.wait { host.search.panel == nil }
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            XCTAssertTrue(host.focused.isEmpty)
        }
    }

    func testSourceMoveAndSpaceSwitchClearTitles() throws {
        let host = try SearchHost()
        defer { host.stop() }
        let local = host.local.frame, remote = host.remote.frame
        let lock = NSLock()
        var bounds = local
        host.privacy.hideMirrors = true
        host.start(WindowSearchCatalog(windows: { [AXUIElementCreateApplication($0)] },
            frame: { _, _, _ in lock.withLock { bounds } }, minimized: { _ in false }, title: { _ in "已打开" }))
        try host.click()
        let first = try host.loaded()
        XCTAssertEqual(first.table.numberOfRows, 2)
        lock.withLock { bounds = remote }
        try host.wait { host.search.panel == nil }
        XCTAssertTrue(first.all.isEmpty)
        try host.click()
        let mirrored = try host.loaded()
        XCTAssertTrue(mirrored.all.isEmpty)
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        XCTAssertNil(host.search.panel)
    }
}

/// Real application commands, isolated preferences and event delivery. No system hotkey, input, or app activation.
@MainActor
private final class SearchHost {
    let f = ShortcutFixture()
    let local: PreviewPrivacyDisplay
    let remote: PreviewPrivacyDisplay
    lazy var privacy = PreviewPrivacy(defaults: f.defaults) { [local, remote] _ in [local, remote] }
    lazy var keys = DockEchoShortcuts(defaults: f.defaults, registrar: f.registrar, notifications: f.center) { [weak self] in
        self?.f.display
    }
    var host: AppDelegate!
    var search: WindowSearchController!
    var item: NSMenuItem!
    var scopes = [Bool]()
    var focused = [WindowInfo]()
    var explanations = 0
    var authorized = true

    init() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) })
        local = PreviewPrivacyDisplay(id: ScreenGeometry.displayKey(screen), name: "示例", frame: screen.frame)
        remote = PreviewPrivacyDisplay(id: "remote", name: "示例",
            frame: screen.frame.offsetBy(dx: screen.frame.width, dy: 0), mirrored: true)
        f.display = ScreenGeometry.displayID(screen)
        f.defaults.set(true, forKey: WindowSearchDefaults.enabled)
    }

    func start(_ catalog: WindowSearchCatalog) {
        search = WindowSearchController(defaults: f.defaults, privacy: privacy, catalog: catalog,
            applications: { [unowned self] frontOnly in
                scopes.append(frontOnly)
                let first = WindowSearchApp(pid: 31, bundleID: "org.sample.editor", name: "编辑器")
                let second = WindowSearchApp(pid: 32, bundleID: "org.sample.calendar", name: "日历")
                return frontOnly ? [second] : [first, second]
            }, hasAccess: { [unowned self] in authorized },
            present: { panel in panel.contentView?.layoutSubtreeIfNeeded(); XCTAssertFalse(panel.isVisible) },
            focus: { [unowned self] in XCTAssertTrue(Thread.isMainThread); focused.append($0) },
            explainAccess: { [unowned self] in explanations += 1 })
        host = AppDelegate(settings: .isolated(f.defaults, shortcuts: keys, privacy: privacy), notifications: f.center,
                           windowSearch: search, permissionState: { (false, false) })
        item = host.startCommands().item(withTitle: WindowSearchDefaults.menuTitle)
    }

    func click() throws {
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item))
    }

    func record() throws -> () -> Void {
        keys.beginRecording(.openWindowSearch)
        keys.finishRecording(f.first)
        return try XCTUnwrap(f.registrar.callbacks[f.first])
    }

    func wait(_ condition: () -> Bool) throws {
        let end = Date().addingTimeInterval(1.5)
        while !condition() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(condition())
    }

    func loaded() throws -> WindowSearchPanel {
        let panel = try XCTUnwrap(search.panel)
        try wait { !panel.loading }
        return panel
    }

    func stop() {
        host?.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
        f.cleanUp()
    }
}
