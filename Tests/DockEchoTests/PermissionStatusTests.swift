import AppKit
import XCTest
@testable import DockEcho

@MainActor
final class PermissionStatusTests: XCTestCase {
    func testSearchOnlyTargetsTheGeneralPermissionsGroup() {
        for query in ["权限状态", "辅助功能", "屏幕录制", "重新检查"] {
            let result = SettingsSearchIndex.results(for: query)
            XCTAssertEqual(result.map(\.key), ["permission-status"], query)
            XCTAssertEqual(result.first?.category, .general)
        }
    }

    func testReportsNeverStandInForActualResultsOrResurrectHistory() {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let privacy = PreviewPrivacy(defaults: f.defaults)
        var reports = (true, true)
        var replies = [(Bool?) -> Void]()
        let status = PermissionStatus(privacy: privacy, notifications: f.center, reports: { _ in reports },
                                      probe: { replies.append($0) })
        status.refresh()
        status.refresh()
        XCTAssertEqual(replies.count, 1)
        XCTAssertEqual(status.snapshot.dockRead, .checking)
        replies[0](nil)
        XCTAssertEqual(status.snapshot.dockRead, .unknown)
        XCTAssertTrue(status.snapshot.result(.accessibility).contains("未知"))
        XCTAssertFalse(status.snapshot.confirmed(.accessibility))
        XCTAssertFalse(status.snapshot.confirmed(.screenRecording))
        status.thumbnailSucceeded()
        XCTAssertTrue(status.snapshot.confirmed(.screenRecording))

        reports = (false, false)
        status.refresh()
        replies[1](true)
        XCTAssertEqual(status.snapshot.dockRead, .succeeded)
        XCTAssertFalse(status.snapshot.confirmed(.accessibility), "a successful read doesn't change the report")
        XCTAssertEqual(status.snapshot.thumbnail, .earlier)
        XCTAssertFalse(status.snapshot.confirmed(.screenRecording))
        status.thumbnailSucceeded()
        XCTAssertEqual(status.snapshot.thumbnail, .succeeded)
        XCTAssertFalse(status.snapshot.confirmed(.screenRecording), "no checkmark against a negative preflight")

        reports = (true, true)
        status.refresh()
        let late = replies[2]
        XCTAssertEqual(status.snapshot.thumbnail, .earlier)
        status.thumbnailSucceeded()
        f.center.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        XCTAssertEqual(status.snapshot.thumbnail, .earlier)
        XCTAssertFalse(status.snapshot.confirmed(.screenRecording))
        replies[3](false)
        late(true)
        XCTAssertEqual(status.snapshot.dockRead, .unavailable)
        XCTAssertFalse(status.snapshot.confirmed(.accessibility))
        status.thumbnailSucceeded()
        XCTAssertTrue(status.snapshot.confirmed(.screenRecording))
        XCTAssertTrue(f.defaults.persistentDomain(forName: f.suite)?.isEmpty ?? true)
    }

    func testAccessibilityOnlyTimeoutIgnoresLateSuccessAndDoesNotPoll() {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let privacy = PreviewPrivacy(defaults: f.defaults)
        var reads = 0
        var reply: ((Bool?) -> Void)?
        let status = PermissionStatus(privacy: privacy, notifications: f.center, reports: { includeScreen in
            XCTAssertFalse(includeScreen)
            reads += 1
            return (true, nil)
        }, probe: { reply = $0 })
        status.refresh(includeScreen: false)
        f.center.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        XCTAssertEqual(status.snapshot.dockRead, .checking)
        RunLoop.main.run(until: Date().addingTimeInterval(PermissionStatusText.probeDeadline + 0.1))
        XCTAssertEqual(status.snapshot.dockRead, .unknown)
        reply?(true)
        XCTAssertEqual(status.snapshot.dockRead, .unknown)
        XCTAssertNil(status.snapshot.recording)
        XCTAssertEqual(reads, 2)
    }

    func testProtectionUsesOnlyReportsAndRetiresOutstandingReads() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let privacy = PreviewPrivacy(defaults: f.defaults)
        var replies = [(Bool?) -> Void]()
        var reports = (true, true)
        let status = PermissionStatus(privacy: privacy, notifications: f.center, reports: { _ in reports },
                                      probe: { replies.append($0) })
        status.refresh()
        let late = try XCTUnwrap(replies.first)
        privacy.presentationProtected = true
        status.thumbnailSucceeded()
        reports = (false, false)
        status.refresh(recheck: true)
        f.center.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        XCTAssertEqual(replies.count, 1)
        XCTAssertEqual(status.snapshot.recording, false)
        for permission in AssistantPermission.allCases {
            XCTAssertTrue(status.snapshot.result(permission).contains("演示保护"))
            XCTAssertFalse(status.snapshot.confirmed(permission))
        }
        privacy.presentationProtected = false
        XCTAssertEqual(replies.count, 2)
        replies[1](nil)
        late(true)
        XCTAssertEqual(status.snapshot.dockRead, .unknown)
        XCTAssertEqual(status.snapshot.thumbnail, .unverified)
    }

    func testCaptureChoiceCancelsDelayedSettingsAndRefreshesOnlyTheSystemReport() {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        var grant = true, requests = 0, probes = 0
        let privacy = PreviewPrivacy(defaults: f.defaults)
        let actions = PermissionActions(requestRecording: { requests += 1; return true },
                                        open: { _ in XCTFail("Obsolete settings action") })
        let status = PermissionStatus(privacy: privacy, notifications: f.center, reports: { _ in (true, grant) },
                                      probe: { probes += 1; $0(true) }, actions: actions)
        status.refresh()
        status.thumbnailSucceeded()
        XCTAssertTrue(status.snapshot.confirmed(.screenRecording))
        status.requestRecording(fromAssistant: true)
        privacy.noScreenCapture = true
        grant = false
        privacy.noScreenCapture = false
        RunLoop.main.run(until: Date().addingTimeInterval(PermissionStatusText.settingsDelay + 0.1))
        XCTAssertEqual(requests, 1)
        XCTAssertEqual(probes, 1)
        XCTAssertEqual(status.snapshot.recording, false)
        XCTAssertEqual(status.snapshot.thumbnail, .earlier)
    }

    func testAssistantOptOutSuppressesLaunchSuggestionAndEvenStaleRequestActions() throws {
        _ = NSApplication.shared
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        var settings = DockEchoSettings.isolated(f.defaults)
        var grant = false
        let status = PermissionStatus(privacy: settings.privacy, notifications: f.center, reports: { _ in (true, grant) },
                                      probe: { $0(true) }, actions: settings.permissions.actions)
        settings.permissions = status
        let app = AppDelegate(settings: settings, notifications: f.center)
        defer { app.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
        let menu = app.startCommands()
        let submenu = try XCTUnwrap(menu.item(withTitle: "Permissions")?.submenu)
        let request = try XCTUnwrap(submenu.item(withTitle: "申请屏幕录制…"))
        XCTAssertEqual(PermissionsAssistant.missingAtLaunch(status: status, defaults: f.defaults), [.screenRecording])
        let existing = Set(NSApp.windows)
        let assistant = PermissionsAssistant(status: status, defaults: f.defaults)
        defer { withExtendedLifetime(assistant) {} }
        let window = try XCTUnwrap(NSApp.windows.first { !existing.contains($0) && $0.title == "Welcome to DockEcho" })
        defer { window.close() }
        let ui = LaunchGroupUI(window: window)
        try ui.click("下一步")
        let toggle = try XCTUnwrap(ui.controls(NSButton.self).first { $0.title == "只用图标和标题" })
        XCTAssertTrue(toggle.isHidden)
        try ui.click("下一步")
        XCTAssertFalse(toggle.isHidden)
        let open = try XCTUnwrap(ui.controls(NSButton.self).first { $0.title == "申请并打开系统设置…" })
        try ui.click(toggle.title)
        XCTAssertTrue(f.defaults.noScreenCapture)
        XCTAssertTrue(request.isHidden && open.isHidden)
        XCTAssertTrue(try XCTUnwrap(ui.controls(SettingsMockView.self).first).isHidden)
        for report in [false, true] {
            grant = report
            try ui.click("重新检查")
            status.thumbnailSucceeded()
            XCTAssertEqual(status.snapshot.recording, report)
            XCTAssertTrue(status.snapshot.confirmed(.accessibility))
            XCTAssertFalse(status.snapshot.confirmed(.screenRecording))
            XCTAssertTrue(status.snapshot.result(.screenRecording).contains("你已选择"))
            XCTAssertTrue(status.snapshot.guidance(.screenRecording).contains("预览隐私"))
            XCTAssertEqual(PermissionsAssistant.missingAtLaunch(status: status, defaults: f.defaults), [])
            // The injected requests and pane openers fail the test if either is called.
            XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(request.action), to: request.target, from: request))
            XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(open.action), to: open.target, from: open))
        }
        settings.privacy.noScreenCapture = false
        XCTAssertEqual(toggle.state, .off)
        XCTAssertFalse(request.isHidden || open.isHidden)
        XCTAssertEqual(status.snapshot.thumbnail, .unverified)
    }

    func testMenuAndAssistantFollowTheSameRecheckWithoutRequestingAccess() throws {
        _ = NSApplication.shared
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        var settings = DockEchoSettings.isolated(f.defaults)
        var reports = (true, true), result: Bool? = true
        var requests = [AssistantPermission](), opens = [AssistantPermission]()
        let actions = PermissionActions(accessibilityAvailable: { false },
            requestAccessibility: { requests.append(.accessibility) },
            requestRecording: { requests.append(.screenRecording); return false }, open: { opens.append($0) })
        let status = PermissionStatus(privacy: settings.privacy, notifications: f.center, reports: { _ in reports },
                                      probe: { $0(result) }, actions: actions)
        settings.permissions = status
        let app = AppDelegate(settings: settings, notifications: f.center)
        defer { app.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
        let before = f.defaults.persistentDomain(forName: f.suite) as NSDictionary?
        let archive = PortableSetting.snapshot(f.defaults)
        let menu = app.startCommands()
        app.menuNeedsUpdate(menu)
        let submenu = try XCTUnwrap(menu.item(withTitle: "Permissions")?.submenu)
        let ax = try XCTUnwrap(submenu.items.first { $0.title.hasPrefix("辅助功能") })
        let screen = try XCTUnwrap(submenu.items.first { $0.title.hasPrefix("屏幕录制") })
        let existing = Set(NSApp.windows)
        let assistant = PermissionsAssistant(status: status, defaults: f.defaults)
        defer { withExtendedLifetime(assistant) {} }
        let window = try XCTUnwrap(NSApp.windows.first { !existing.contains($0) && $0.title == "Welcome to DockEcho" })
        defer { window.close() }
        let ui = LaunchGroupUI(window: window)
        try ui.click("下一步")
        let toggle = try XCTUnwrap(ui.controls(SettingsMockView.self).first)
        func check(_ item: NSMenuItem, _ permission: AssistantPermission, _ checked: Bool) {
            XCTAssertEqual(item.state, checked ? .on : .off)
            XCTAssertEqual(toggle.isGranted, checked)
            let labels = ui.controls(NSTextField.self).map(\.stringValue)
            let snapshot = status.snapshot
            XCTAssertTrue(labels.contains(snapshot.guidance(permission)))
            XCTAssertTrue(labels.contains(snapshot.report(permission) + "\n" + snapshot.result(permission)))
            XCTAssertTrue(item.title.contains(snapshot.report(permission)))
            XCTAssertTrue(item.title.contains(snapshot.result(permission)))
            XCTAssertTrue(item.attributedTitle?.string.contains(snapshot.guidance(permission)) == true)
        }
        func perform(_ title: String) throws {
            let item = try XCTUnwrap(submenu.item(withTitle: title))
            submenu.performActionForItem(at: submenu.index(of: item))
        }
        check(ax, .accessibility, true)
        result = nil
        try perform("重新检查")
        check(ax, .accessibility, false)
        try ui.click("下一步")
        check(screen, .screenRecording, false)
        status.thumbnailSucceeded()
        check(screen, .screenRecording, true)
        reports = (false, false)
        try ui.click("重新检查")
        XCTAssertTrue(screen.title.contains("本次运行曾"))
        check(screen, .screenRecording, false)
        XCTAssertEqual(PermissionsAssistant.missingAtLaunch(status: status, defaults: f.defaults),
                       [.accessibility, .screenRecording])
        reports = (true, true)
        f.center.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        check(screen, .screenRecording, false)
        status.thumbnailSucceeded()
        check(screen, .screenRecording, true)
        XCTAssertTrue(requests.isEmpty && opens.isEmpty)
        XCTAssertEqual(f.defaults.persistentDomain(forName: f.suite) as NSDictionary?, before)
        XCTAssertEqual(PortableSetting.snapshot(f.defaults), archive)

        try perform("申请辅助功能…")
        try perform("申请屏幕录制…")
        XCTAssertEqual(requests, [.accessibility, .screenRecording])
        XCTAssertEqual(opens, requests)
        try ui.click("申请并打开系统设置…")
        RunLoop.main.run(until: Date().addingTimeInterval(PermissionStatusText.settingsDelay + 0.1))
        XCTAssertEqual(requests, [.accessibility, .screenRecording, .screenRecording])
        XCTAssertEqual(opens, requests)
    }
}
