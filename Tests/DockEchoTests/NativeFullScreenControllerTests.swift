import AppKit
import XCTest
@testable import DockEcho

@MainActor
final class NativeFullScreenControllerTests: XCTestCase {
    private let enabled = DisplayPreferences(hideInFullScreen: true)

    private func display(_ screen: NSScreen, _ host: DockController) -> DisplayChoice {
        DisplayChoice(id: host.displayKey(screen), name: "同名屏", frame: screen.frame)
    }

    private func finish(_ host: DockController) async throws {
        let read = try XCTUnwrap(host.fullScreenRefresh)
        await read.value
        XCTAssertNil(host.fullScreenRefresh)
    }

    func testLocalOnlyOptInLegacyCorruptionAndReset() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let a = UUID().uuidString, b = UUID().uuidString
        let portable = SettingsArchive(defaults: f.defaults).items
        var values: [String: Any] = ["orientation": "right", "hideOnOverlap": true]
        for flag: Any? in [nil, "yes"] {
            values["hideInFullScreen"] = flag
            let data = try PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0)
            f.defaults.set(data, forKey: DisplayPreferenceConstants.keyPrefix + a)
            XCTAssertEqual(DisplayPreferences.load(for: a, defaults: f.defaults),
                           DisplayPreferences(orientation: .right, hideOnOverlap: true))
        }
        enabled.save(for: a, defaults: f.defaults)
        enabled.save(for: "42", defaults: f.defaults)
        let fresh = try XCTUnwrap(UserDefaults(suiteName: f.suite))
        XCTAssertEqual(DisplayPreferences.load(for: a, defaults: fresh), enabled)
        XCTAssertFalse(DisplayPreferences.load(for: "42", defaults: fresh).hideInFullScreen)
        XCTAssertFalse(DisplayPreferences.load(for: b, defaults: fresh).hideInFullScreen)
        XCTAssertEqual(SettingsArchive(defaults: fresh).items, portable)
        DisplayPreferences().save(for: a, defaults: fresh)
        XCTAssertNil(fresh.object(forKey: DisplayPreferenceConstants.keyPrefix + a))
    }

    func testOnlyConfirmedCopyLosesReservationAndHoverAndRestartsFromCurrentRules() async throws {
        let f = try OverlapFixture()
        defer { f.close() }
        let host = f.host
        let a = ScreenGeometry.displayID(f.main), b = ScreenGeometry.displayID(f.left)
        let displayA = display(f.main, host), displayB = display(f.left, host)
        let old = try XCTUnwrap(f.copies[a]), other = try XCTUnwrap(f.copies[b])
        let otherFrame = other.frame
        let original = try XCTUnwrap(host.iconLayout(for: displayB))
        let reservation = try XCTUnwrap(host.reservations().first)
        host.refreshFullScreen()
        XCTAssertNil(host.fullScreenRefresh)
        var dismissed = 0, hovered = 0
        host.onDismissPreviews = { dismissed += 1 }
        host.onHover = { _ in hovered += 1 }
        let event = DockHover.app(HoverTarget(bundleID: "Notes", anchor: old.frame, screen: f.main, orientation: .bottom))
        old.onHover?(event)
        let retiredHover = old.onHover
        host.readFullScreen = {
            XCTAssertFalse(Thread.isMainThread)
            XCTAssertEqual($0.map(\.id), [a])
            return [a, b] // 未开启的另一屏即使误报也不允许让位。
        }
        f.save(enabled, f.main)
        try await finish(host)
        XCTAssertEqual(host.copyStatus(for: displayA), .nativeFullScreen)
        XCTAssertNil(host.iconLayout(for: displayA))
        XCTAssertTrue(host.reservations().isEmpty)
        XCTAssertEqual(dismissed, 1)
        retiredHover?(event)
        host.routeHover(event)
        XCTAssertEqual(hovered, 1)
        XCTAssertTrue(f.copies[b] === other)
        XCTAssertEqual(host.iconLayout(for: displayB), original)
        XCTAssertEqual(other.frame, otherFrame)
        XCTAssertNil(old.onHover)
        XCTAssertEqual(old.animationBehavior, .none)
        var now = enabled
        now.orientation = .right
        f.save(now, f.main)
        host.readFullScreen = { _ in [] } // 未知或退出均不能沿用旧结论。
        host.refreshFullScreen()
        try await finish(host)
        XCTAssertFalse(f.copies[a] === old)
        XCTAssertEqual(host.reservations().first?.orientation, .right)
        XCTAssertNotEqual(host.reservations().first, reservation)
        XCTAssertEqual(dismissed, 1)
        XCTAssertTrue(f.copies[b] === other)
    }

    func testBothArmedNeverTransferStateOrCloseOtherPreview() async throws {
        let f = try OverlapFixture()
        defer { f.close() }
        let a = ScreenGeometry.displayID(f.main), b = ScreenGeometry.displayID(f.left)
        let host = f.host
        let key = UUID().uuidString
        host.displayKey = { ScreenGeometry.displayID($0) == b ? key : ScreenGeometry.displayKey($0) }
        host.independentDisplay = { _ in true }
        let displayA = display(f.main, host), displayB = display(f.left, host)
        let other = try XCTUnwrap(f.copies[b])
        let oldFrame = other.frame
        var dismissed = 0
        host.onDismissPreviews = { dismissed += 1 }
        other.onHover?(.app(HoverTarget(bundleID: "Notes", anchor: oldFrame, screen: f.left, orientation: .bottom)))
        host.readFullScreen = { _ in [a] }
        enabled.save(for: key, defaults: f.defaults)
        f.save(enabled, f.main)
        try await finish(host)
        XCTAssertEqual(host.copyStatus(for: displayA), .nativeFullScreen)
        XCTAssertNotNil(host.iconLayout(for: displayB))
        XCTAssertEqual(other.frame, oldFrame)
        XCTAssertEqual(dismissed, 0)
        host.readFullScreen = { _ in [b] }
        host.refreshFullScreen()
        try await finish(host)
        XCTAssertNotNil(host.iconLayout(for: displayA))
        XCTAssertEqual(host.copyStatus(for: displayB), .nativeFullScreen)
        XCTAssertEqual(dismissed, 1)
        host.readFullScreen = { _ in [b] }
        DisplayPreferences().save(for: key, defaults: f.defaults)
        XCTAssertNotNil(host.iconLayout(for: displayB))
        try await finish(host)
        XCTAssertNotNil(host.iconLayout(for: displayB))
        XCTAssertNotNil(host.iconLayout(for: displayA))
    }

    func testOldSpaceTimeoutProtectionHideDisconnectAndReusedDisplayCannotReplay() async throws {
        let f = try OverlapFixture()
        defer { f.close() }
        let host = f.host
        let a = ScreenGeometry.displayID(f.main)
        let choice = display(f.main, host)
        let entered = expectation(description: "旧空间正在核对 AX")
        let gate = DispatchSemaphore(value: 0)
        host.readFullScreen = { _ in
            entered.fulfill()
            XCTAssertEqual(gate.wait(timeout: .now() + 3), .success)
            return [a]
        }
        f.save(enabled, f.main)
        let pending = try XCTUnwrap(host.fullScreenRefresh)
        await fulfillment(of: [entered], timeout: 1)
        host.readFullScreen = { _ in [] }
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        XCTAssertTrue(pending.isCancelled)
        try await finish(host)
        gate.signal()
        await pending.value
        XCTAssertNotNil(host.iconLayout(for: choice))
        var time: TimeInterval = 12
        host.fullScreenNow = { time }
        host.readFullScreen = { _ in [a] }
        host.refreshFullScreen()
        time += DisplayPreferenceConstants.fullScreenSampleLifetime
        try await finish(host)
        XCTAssertNotNil(host.iconLayout(for: choice))
        host.refreshFullScreen()
        try await finish(host)
        XCTAssertEqual(host.copyStatus(for: choice), .nativeFullScreen)
        f.privacy.presentationProtected = true
        host.refreshFullScreen()
        XCTAssertNil(host.fullScreenRefresh)
        XCTAssertNotNil(host.iconLayout(for: choice))
        host.copiesHidden = true
        f.privacy.presentationProtected = false
        XCTAssertNil(host.fullScreenRefresh)
        XCTAssertEqual(host.copyStatus(for: choice), .hiddenAll)
        host.copiesHidden = false
        let stale = try XCTUnwrap(host.fullScreenRefresh)
        f.screens = [f.left, f.right]
        f.apply()
        XCTAssertTrue(stale.isCancelled)
        await stale.value
        XCTAssertNil(host.fullScreenRefresh)
        XCTAssertNil(host.iconLayout(for: choice))
        f.screens = [f.main, f.left, f.right]
        f.apply()
        let old = try XCTUnwrap(host.fullScreenRefresh)
        let newKey = UUID().uuidString
        host.displayKey = { ScreenGeometry.displayID($0) == a ? newKey : ScreenGeometry.displayKey($0) }
        await old.value
        XCTAssertNotNil(host.iconLayout(for: choice), "读取完成时显示器身份已变，不采纳过期结果")
        f.apply()
        XCTAssertNil(host.fullScreenRefresh)
        XCTAssertNotNil(host.iconLayout(for: display(f.main, host)))
    }

    func testReturnDoesNotSkipSeamDwellOrReuseOverlapSample() async throws {
        let f = try OverlapFixture()
        defer { f.close() }
        let host = f.host
        host.readReduceMotion = { true }
        let a = ScreenGeometry.displayID(f.main)
        var profile = DisplayPreferences(orientation: .right, autohide: true, revealDelay: .immediate, hideInFullScreen: true)
        host.readFullScreen = { _ in [] }
        f.save(profile, f.main)
        try await finish(host)
        let copy = try XCTUnwrap(f.copies[a])
        let edge = NSPoint(x: f.main.frame.maxX - 1, y: copy.frame.midY)
        host.mouseLocation = { edge }
        let start = Date()
        copy.autohideTick(mouse: edge, now: start)
        host.readFullScreen = { _ in [a] }
        host.refreshFullScreen()
        try await finish(host)
        host.readFullScreen = { _ in [] }
        host.refreshFullScreen()
        try await finish(host)
        let returned = try XCTUnwrap(f.copies[a])
        XCTAssertFalse(returned === copy)
        for delta in [1.0, 1.12, 1.16] {
            returned.autohideTick(mouse: edge, now: start.addingTimeInterval(delta))
            XCTAssertEqual(returned.alphaValue, delta < 1.15 ? 0 : 1)
        }
        f.sample([f.main], covering: f.main)
        profile.hideOnOverlap = true
        f.save(profile, f.main)
        try await f.finish()
        try await f.confirm()
        XCTAssertTrue(returned.ignoresMouseEvents)
        host.readFullScreen = { _ in [a] }
        host.refreshFullScreen()
        try await finish(host)
        XCTAssertNil(host.countRefresh)
        f.sample([f.main])
        host.readFullScreen = { _ in [] }
        host.refreshFullScreen()
        try await finish(host)
        // 全屏回调已启动重叠重采样；后台可能在恢复本测试前已返回。
        await host.countRefresh?.value
        XCTAssertNil(host.countRefresh)
        let fresh = try XCTUnwrap(f.copies[a])
        XCTAssertFalse(fresh === returned)
        XCTAssertFalse(fresh.ignoresMouseEvents)
        XCTAssertNotNil(fresh.overlapShelf)
        XCTAssertTrue(host.reservations().isEmpty)
    }
}
