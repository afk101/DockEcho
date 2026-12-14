import AppKit
import XCTest
@testable import DockEcho

@MainActor
final class IdleSleepCommandsTests: XCTestCase {
    private func click(_ item: NSMenuItem) throws {
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item))
    }

    private func command(_ menu: NSMenu) throws -> NSMenuItem {
        let matches = menu.items.filter { $0.title.contains("唤醒") }
        XCTAssertEqual(matches.count, 1)
        let item = try XCTUnwrap(matches.first)
        XCTAssertFalse(item.isHidden)
        XCTAssertEqual(item.accessibilityLabel(), item.title)
        XCTAssertTrue(item.keyEquivalent.isEmpty)
        return item
    }

    func testExplicitStartStableEndTimeEarlyStopDisableQuitAndReopen() throws {
        _ = NSApplication.shared
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let defaults = f.defaults
        let settings = DockEchoSettings.isolated(defaults, shortcuts: f.makeManager())
        var durations = [TimeInterval]()
        var releases = [UInt32]()
        let session = IdleSleepSession(create: { durations.append($0); return UInt32(durations.count) },
                                       release: { releases.append($0); return true })
        let app = AppDelegate(settings: settings, notifications: f.center, idleSleep: session,
                              permissionState: { (false, false) })
        let menu = app.startCommands()
        let quit = Notification(name: NSApplication.willTerminateNotification)
        defer { app.applicationWillTerminate(quit) }
        XCTAssertFalse(menu.items.contains { $0.title.contains("唤醒") })
        defaults.set(true, forKey: IdleSleepDefaults.enabled)
        let begin = try command(menu)
        XCTAssertEqual(begin.title, "临时保持唤醒 30 分钟")
        XCTAssertEqual(begin.state, .off)
        XCTAssertTrue(durations.isEmpty)
        try click(begin)
        try click(begin)
        let end = try command(menu)
        XCTAssertEqual(end.state, .on)
        XCTAssertTrue(end.title.hasSuffix("立即结束"))
        guard case .active(let date) = session.state else { return XCTFail("No end date") }
        XCTAssertTrue(end.title.contains(DateFormatter.localizedString(from: date, dateStyle: .none, timeStyle: .short)))
        defaults.set(120, forKey: IdleSleepDefaults.duration)
        app.menuNeedsUpdate(menu)
        XCTAssertTrue(try command(menu) === end)
        XCTAssertEqual(durations, [1800])
        try click(end)
        XCTAssertEqual(releases, [1])
        XCTAssertEqual(try command(menu).title, "临时保持唤醒 120 分钟")
        try click(command(menu))
        try click(end) // stale end from session 1
        let second = try command(menu)
        XCTAssertEqual(second.state, .on)
        defaults.set(false, forKey: IdleSleepDefaults.enabled)
        XCTAssertEqual(releases, [1, 2])
        XCTAssertFalse(menu.items.contains { $0.title.contains("唤醒") })
        defaults.set(true, forKey: IdleSleepDefaults.enabled)
        try click(command(menu))
        app.applicationWillTerminate(quit)
        XCTAssertEqual(releases, [1, 2, 3])
        XCTAssertEqual(try command(app.startCommands()).state, .off)
        XCTAssertEqual(durations, [1800, 7200, 7200])
        XCTAssertEqual(f.registrar.attempts, 0)
    }

    func testFailedRequestsDisplayOnlyRetryAndExpiryCannotRestartFromAnOldEndClick() throws {
        _ = NSApplication.shared
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        f.defaults.set(true, forKey: IdleSleepDefaults.enabled)
        var attempts = 0
        var releases = 0
        let session = IdleSleepSession(secondsPerMinute: 0.01, create: { _ in
            attempts += 1
            return attempts > 1 ? 26 : nil
        }, release: { _ in releases += 1; return releases > 1 })
        let app = AppDelegate(settings: .isolated(f.defaults), notifications: f.center, idleSleep: session)
        defer { app.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
        let menu = app.startCommands()
        try click(command(menu))
        XCTAssertEqual(try command(menu).state, .off)
        XCTAssertTrue(try command(menu).title.hasPrefix("未能保持唤醒"))
        try click(command(menu))
        let stop = try command(menu)
        try click(stop)
        XCTAssertEqual(try command(menu).state, .off)
        XCTAssertTrue(try command(menu).title.hasSuffix("重试结束"))
        let limit = Date().addingTimeInterval(2)
        while session.state != .idle, Date() < limit {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertEqual(try command(menu).title, "临时保持唤醒 30 分钟")
        try click(stop)
        XCTAssertEqual(session.state, .idle)
        XCTAssertEqual(attempts, 2)
        XCTAssertEqual(releases, 2)
    }
}
