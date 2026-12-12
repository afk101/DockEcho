import AppKit
import Carbon.HIToolbox
import XCTest
@testable import DockEcho

/// Real menu, private preferences and only injected processes. Never order any windows.
@MainActor
final class RecoveryHost {
    let suite = "DockEcho.Recovery." + UUID().uuidString
    let defaults: UserDefaults
    let privacy: PreviewPrivacy
    let controller: OffscreenController
    let workspace = NotificationCenter()
    let app: AppDelegate
    let menu: NSMenu
    var reports = [MoveUndoPanel]()
    var item: NSMenuItem { menu.item(withTitle: "找回屏外窗口…")! }
    var reads = 0

    init(_ display: MoveDisplay, undo: MoveUndo? = nil) {
        _ = NSApplication.shared
        defaults = UserDefaults(suiteName: suite)!
        privacy = PreviewPrivacy(defaults: defaults) { mirrored in
            [PreviewPrivacyDisplay(id: display.key, name: "示例屏幕", frame: display.frame, mirrored: mirrored)]
        }
        controller = OffscreenController(defaults: defaults, privacy: privacy, workspace: workspace)
        controller.destination = { display.key }
        controller.displays = { [display] }
        controller.applications = { [] }
        controller.idle = { true }
        controller.hasAccess = { true }
        controller.present = { $0.contentView?.layoutSubtreeIfNeeded() }
        app = AppDelegate(settings: .isolated(defaults, privacy: privacy), notifications: NotificationCenter(),
                          offscreen: controller, moveUndo: undo, presentMoveNotice: { _ in },
                          permissionState: { (false, false) })
        menu = app.startCommands()
        controller.feedback = { [weak self] in self?.reports.append($0) }
    }

    func stop() {
        app.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
        defaults.removePersistentDomain(forName: suite)
    }

    func sample(_ f: PairFixture) {
        f.frames[0].origin.x = f.screen.frame.maxX + 30
        let selected = f.members[0]
        controller.applications = { [weak self] in self?.reads += 1; return [selected.owner] }
        controller.catalog.access = f.access
        controller.catalog.members = { _ in [selected.target.element] }
        controller.catalog.windowID = { _ in selected.target.windowID }
        controller.catalog.initialFrame = { _ in f.frames[0] }
        controller.catalog.title = { _ in "隔离-294" }
    }

    func open(wait: Bool = true) throws -> OffscreenPanel {
        app.menuNeedsUpdate(menu)
        XCTAssertFalse(item.isHidden)
        XCTAssertTrue(item.isEnabled)
        menu.performActionForItem(at: menu.index(of: item))
        let picker = try XCTUnwrap(controller.panel)
        if wait { settle { !picker.loading } }
        return picker
    }

    func settle(_ complete: () -> Bool) {
        let deadline = Date().addingTimeInterval(5)
        while !complete() && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(complete())
    }

    func choose(_ picker: OffscreenPanel) throws {
        try picker.pressSearchKey(kVK_Return)
        settle { !controller.busy }
        XCTAssertNil(controller.panel)
        XCTAssertTrue(picker.filtered.isEmpty)
    }
}

@MainActor
final class OffscreenEntryTests: XCTestCase {
    func testSettingsSwitchesAndMenuSurviveReopening() throws {
        _ = NSApplication.shared
        let env = ProcessInfo.processInfo.environment
        let phase = env["DOCKECHO_RECOVERY_PHASE"]
        let id = env["DOCKECHO_RECOVERY_SUITE"].flatMap(UUID.init(uuidString:)) ?? UUID()
        let suite = "DockEcho.Recovery.Settings." + id.uuidString
        for reopen in phase == "read" ? [true] : [false, true] {
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { if reopen { defaults.removePersistentDomain(forName: suite) } }
            let settings = DockEchoSettings.isolated(defaults)
            let delegate = settings.isolatedHost().app
            defer { delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
            let row = try XCTUnwrap(delegate.startCommands().item(withTitle: "找回屏外窗口…"))
            XCTAssertEqual(row.isHidden, !reopen)
            XCTAssertTrue(row.keyEquivalent.isEmpty)
            let existing = NSApp.windows
            let page = DockEchoSettingsWindow(settings: settings)
            defer { withExtendedLifetime(page) {} }
            let window = try XCTUnwrap(NSApp.windows.first { !existing.contains($0) && $0.title == SettingsWindowText.title })
            defer { window.close() }
            window.setContentSize(reopen ? SettingsWindowLayout.minimumSize : SettingsWindowLayout.size)
            let ui = LaunchGroupUI(window: window)
            ui.settle()
            func boundSwitch(_ key: String) throws -> NSSwitch {
                XCTAssertEqual(defaults.bool(forKey: key), reopen, key)
                let controls = ui.controls(NSSwitch.self)
                let before = controls.map(\.state)
                defaults.set(!reopen, forKey: key)
                ui.settle()
                let changed = controls.indices.filter { before[$0] != controls[$0].state }
                defaults.set(reopen, forKey: key)
                ui.settle()
                XCTAssertEqual(changed.count, 1, key)
                let index = try XCTUnwrap(changed.first)
                XCTAssertEqual(before[index], reopen ? .on : .off)
                return controls[index]
            }
            let enabled = try boundSwitch(OffscreenDefaults.enabled)
            let keep = try boundSwitch(OffscreenDefaults.keepSize)
            XCTAssertTrue(enabled.isEnabled)
            XCTAssertEqual(keep.isEnabled, reopen)
            if !reopen {
                enabled.performClick(nil)
                ui.settle()
                XCTAssertFalse(defaults.offscreenKeepSize)
                XCTAssertTrue(keep.isEnabled)
                keep.performClick(nil)
                ui.settle()
            }
            XCTAssertFalse(row.isHidden)
            XCTAssertTrue(defaults.offscreenEnabled && defaults.offscreenKeepSize)
            XCTAssertEqual(Set(defaults.persistentDomain(forName: suite)?.keys.map { $0 } ?? []),
                           [OffscreenDefaults.enabled, OffscreenDefaults.keepSize])
            keep.scrollToVisible(keep.bounds.insetBy(dx: 0, dy: -SettingsWindowLayout.margin))
            ui.settle()
            let root = try XCTUnwrap(window.contentView)
            for toggle in [enabled, keep] { XCTAssertTrue(root.bounds.contains(toggle.convert(toggle.bounds, to: root))) }
            try renderRecovery(root, reopen ? "settings-dark" : "settings-light", dark: reopen)
            XCTAssertTrue(defaults.synchronize())
            if phase == "write" { return }
            if reopen {
                enabled.performClick(nil)
                ui.settle()
                XCTAssertTrue(row.isHidden)
                XCTAssertFalse(keep.isEnabled)
                XCTAssertTrue(defaults.offscreenKeepSize && defaults.moveUndoEnabled)
            }
        }
    }

    func testOnDemandOnlyNoAccessNoSourceAndEmpty() throws {
        let f = PairFixture(), host = RecoveryHost(f.screen)
        defer { host.stop() }
        host.sample(f)
        XCTAssertTrue(host.item.isHidden)
        host.menu.performActionForItem(at: host.menu.index(of: host.item))
        XCTAssertNil(host.controller.panel)
        host.defaults.set(true, forKey: OffscreenDefaults.enabled)
        host.app.menuNeedsUpdate(host.menu)
        XCTAssertEqual(host.reads, 0)
        host.controller.hasAccess = { false }
        let denied = try host.open()
        XCTAssertTrue(denied.empty.stringValue.contains("辅助功能"))
        try renderRecovery(XCTUnwrap(denied.contentView), "permission", dark: false)
        host.controller.hasAccess = { true }
        host.privacy.excludeDisplay("disconnected", true)
        XCTAssertNil(host.controller.panel)
        let blocked = try host.open()
        XCTAssertTrue(blocked.empty.stringValue.contains("原屏幕"))
        try renderRecovery(XCTUnwrap(blocked.contentView), "privacy", dark: true)
        host.privacy.excludeDisplay("disconnected", false)
        host.privacy.hideMirrors = true
        host.menu.performActionForItem(at: host.menu.index(of: host.item))
        XCTAssertNil(host.controller.panel)
        host.privacy.hideMirrors = false
        XCTAssertEqual(host.reads, 0)
        host.privacy.excludeApp(f.members[0].owner.bundleID, true)
        let empty = try host.open()
        XCTAssertTrue(empty.filtered.isEmpty)
        XCTAssertTrue(empty.empty.stringValue.contains("没有可移回"))
        try empty.pressSearchKey(kVK_Escape)
        XCTAssertNil(host.controller.panel)
        XCTAssertTrue(f.writes.isEmpty)
    }

    func testStaleSelectionAfterSpaceChangeDisablePrivacyOrKeepSizeCannotAct() throws {
        let f = PairFixture(), host = RecoveryHost(f.screen)
        defer { host.stop() }
        host.sample(f)
        host.defaults.set(true, forKey: OffscreenDefaults.enabled)
        for change in 0..<6 {
            let panel = try host.open()
            let row = try XCTUnwrap(panel.filtered.first)
            let callback = try XCTUnwrap(panel.onChoose)
            switch change {
            case 0: host.workspace.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
            case 1: host.defaults.set(false, forKey: OffscreenDefaults.enabled)
            case 2: host.privacy.presentationProtected = true
            case 3: host.privacy.paused = true
            case 4: host.privacy.excludeApp(row.window.owner.bundleID, true)
            default: host.defaults.set(true, forKey: OffscreenDefaults.keepSize)
            }
            XCTAssertNil(host.controller.panel)
            XCTAssertTrue(panel.filtered.isEmpty)
            if (1...3).contains(change) { XCTAssertTrue(host.item.isHidden) }
            host.defaults.set(true, forKey: OffscreenDefaults.enabled)
            host.privacy.paused = false
            host.privacy.presentationProtected = false
            host.privacy.excludeApp(row.window.owner.bundleID, false)
            host.defaults.set(false, forKey: OffscreenDefaults.keepSize)
            let fresh = try host.open()
            callback(row)
            XCTAssertFalse(host.controller.busy)
            XCTAssertTrue(host.controller.panel === fresh)
            try fresh.pressSearchKey(kVK_Escape)
        }
        XCTAssertTrue(f.writes.isEmpty)
    }

    func testRechecksEntireTopologyPermissionMouseAndDestinationBeforeWrite() throws {
        let f = PairFixture(), host = RecoveryHost(f.screen)
        defer { host.stop() }
        host.sample(f)
        host.defaults.set(true, forKey: OffscreenDefaults.enabled)
        for change in 0..<5 {
            let picker = try host.open()
            XCTAssertEqual(picker.filtered.count, 1)
            switch change {
            case 0: host.controller.displays = { [] }
            case 1: host.controller.hasAccess = { false }
            case 2: host.controller.idle = { false }
            case 3: host.controller.displays = { [f.screen, MoveDisplay(id: 88, key: "reconnected",
                frame: f.screen.frame.offsetBy(dx: 1201, dy: 0), visible: f.screen.visible.offsetBy(dx: 1201, dy: 0))] }
            default:
                host.controller.reservations = {
                    [DockReservation(screenFrame: f.screen.frame, visibleFrame: ScreenGeometry.cocoa(
                        fromQuartz: f.screen.visible, primaryHeight: f.screen.frame.height), orientation: .left, inset: 82)]
                }
            }
            try host.choose(picker)
            XCTAssertTrue(f.writes.isEmpty)
            host.controller.displays = { [f.screen] }
            host.controller.hasAccess = { true }
            host.controller.idle = { true }
            host.controller.reservations = { [] }
        }
        let picker = try host.open()
        let goal = try XCTUnwrap(picker.filtered.first).goal
        try host.choose(picker)
        XCTAssertEqual(f.frames[0], goal)
        XCTAssertEqual(f.writes, [0])
        XCTAssertNil(host.reports.last?.button)
        XCTAssertNil(host.menu.item(withTitle: MoveNoticeLayout.menuTitle))
    }

    func testExistingCrossDisplayUndoSurvivesRecovery() throws {
        let previous = UndoHost(), f = PairFixture()
        let host = RecoveryHost(f.screen, undo: previous.undo)
        defer { host.stop() }
        host.sample(f)
        host.defaults.set(true, forKey: OffscreenDefaults.enabled)
        previous.complete(try previous.begin())
        let ticket = try previous.available()
        let original = try XCTUnwrap(host.menu.item(withTitle: MoveNoticeLayout.menuTitle))
        try host.choose(host.open())
        XCTAssertEqual(f.writes, [0])
        XCTAssertEqual(previous.undo.notice, .available(ticket))
        XCTAssertTrue(original === host.menu.item(withTitle: MoveNoticeLayout.menuTitle))
        XCTAssertEqual(previous.writes, 0)
        host.menu.performActionForItem(at: host.menu.index(of: original))
        try previous.wait { previous.undo.notice == .restored }
        XCTAssertEqual(previous.frame, previous.f.before)
        XCTAssertEqual(f.writes, [0])
    }

    func testLateTitleAfterPresentationDoesNotLeakIntoNewPanel() throws {
        let f = PairFixture(), host = RecoveryHost(f.screen)
        defer { host.stop() }
        host.sample(f)
        host.defaults.set(true, forKey: OffscreenDefaults.enabled)
        let entered = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        let returned = DispatchSemaphore(value: 0)
        host.controller.catalog.title = { _ in
            entered.signal()
            _ = release.wait(timeout: .now() + 3)
            returned.signal()
            return "旧标题"
        }
        let old = try host.open(wait: false)
        XCTAssertEqual(entered.wait(timeout: .now() + 1), .success)
        host.privacy.presentationProtected = true
        XCTAssertNil(host.controller.panel)
        host.privacy.presentationProtected = false
        host.controller.applications = { [] }
        let next = try host.open()
        release.signal()
        XCTAssertEqual(returned.wait(timeout: .now() + 1), .success)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertTrue(next.filtered.isEmpty && old.filtered.isEmpty)
        XCTAssertTrue(f.writes.isEmpty)
    }
}
