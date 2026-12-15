import AppKit
import ScreenCaptureKit
import XCTest
@testable import DockEcho

private func streamError(_ code: SCStreamError.Code) -> NSError {
    NSError(domain: SCStreamErrorDomain, code: code.rawValue)
}

/// Keep cancellation and stream completion independently controllable. No ScreenCaptureKit,
/// permissions, native Dock or window sampling, even when a test changes the screen list.
@MainActor
private final class CoverFixture {
    final class Source: DockMonitoring {
        var visibleDock: VisibleDock?
        var dockDisplay: CGDirectDisplayID?
        func trackBounds(_ enabled: Bool) {}
        func badgeLabels() -> [String: String] { [:] }
    }

    let f = ShortcutFixture()
    let dock = Source()
    let screen: NSScreen
    let display: DisplayChoice
    var screens: [NSScreen]
    var access = true
    var key: String
    var regions: [DockCoverRegion] = []
    var callbacks: [@MainActor (CGImage) -> Void] = []
    var pending: CheckedContinuation<Void, Error>?
    var reveals = 0
    var copies: [DockWindow] = []
    lazy var privacy = PreviewPrivacy(defaults: f.defaults)
    lazy var cover = DockCover(defaults: f.defaults, stream: { [unowned self] region, send in
        XCTAssertNil(self.pending, "New stream started before previous stream completed")
        self.regions.append(region)
        self.callbacks.append(send)
        try await withCheckedThrowingContinuation { self.pending = $0 }
    }, hasAccess: { [unowned self] in self.access }, reveal: { [unowned self] _ in self.reveals += 1 })
    lazy var host = DockController(realDock: dock, defaults: f.defaults, cover: cover, privacy: privacy) {
        [unowned self] in self.copies.append($0)
    }
    var status: CopyStatus { host.copyStatus(for: display) }
    var layer: CALayer? { cover.contentView?.layer }
    var saved: NSDictionary { (f.defaults.persistentDomain(forName: f.suite) ?? [:]) as NSDictionary }

    init(other: Bool = false, enabled: Bool = true) throws {
        _ = NSApplication.shared
        screen = try XCTUnwrap(NSScreen.screens.first)
        key = ScreenGeometry.displayKey(screen)
        display = DisplayChoice(id: key, name: "本屏", frame: screen.frame)
        screens = [screen]
        if other { screens.append(SampleScreen(0xBA25, screen.frame.offsetBy(dx: screen.frame.width, dy: 0))) }
        dock.dockDisplay = ScreenGeometry.displayID(screen)
        dock.visibleDock = SampleDock(id: ScreenGeometry.displayID(screen)).visibleDock
        host.connectedScreens = { [unowned self] in self.screens }
        host.displayKey = { [unowned self] in $0 === self.screen ? self.key : ScreenGeometry.displayKey($0) }
        host.readWindows = { _, _, _ in XCTFail("Unexpected window sample"); return nil }
        host.buildItems = { _, _, _, _ in [DockPreviewSample.front] }
        host.observeDisplayPreferences()
        host.includePrimaryScreen = enabled
    }

    func close() {
        host.copiesHidden = true
        pending?.resume()
        pending = nil
        f.cleanUp()
    }

    func send(_ index: Int) throws {
        let callback = try XCTUnwrap(callbacks.indices.contains(index) ? callbacks[index] : nil)
        callback(try coverImage(regions[index].capturePixelSize))
    }

    func end(_ error: Error? = streamError(.failedApplicationConnectionInterrupted)) throws {
        let continuation = try XCTUnwrap(pending)
        pending = nil
        if let error { continuation.resume(throwing: error) } else { continuation.resume() }
    }

    func interrupt() async throws {
        try await waitFor { self.pending != nil }
        try send(0)
        XCTAssertNotNil(layer?.contents)
        try end()
        try await waitFor { self.status == .interrupted }
        XCTAssertNil(layer?.contents)
    }

    func waitFor(_ condition: () -> Bool) async throws {
        let start = ProcessInfo.processInfo.systemUptime
        while !condition() {
            if ProcessInfo.processInfo.systemUptime - start >= 3 {
                XCTFail(cover.diagnostics)
                throw DockCoverStop.timeout
            }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }
}

@MainActor
final class DockCoverRecoveryTests: XCTestCase {
    func testNativeFullScreenRetiresPresentedAndPendingStreamsEvenAtSameFrame() async throws {
        let x = try CoverFixture(other: true)
        defer { x.close() }
        let id = ScreenGeometry.displayID(x.screen)
        let other = try XCTUnwrap(x.copies.first)
        let initialFrame = other.frame
        func read(_ full: Bool) async throws {
            x.host.readFullScreen = { _ in full ? [id] : [] }
            x.host.refreshFullScreen()
            let task = try XCTUnwrap(x.host.fullScreenRefresh)
            await task.value
        }
        try await x.waitFor { x.pending != nil }
        try x.send(0)
        XCTAssertNotNil(x.layer?.contents)
        x.host.readFullScreen = { _ in [id] }
        DisplayPreferences(hideInFullScreen: true).save(for: x.key, defaults: x.f.defaults)
        let first = try XCTUnwrap(x.host.fullScreenRefresh)
        await first.value
        XCTAssertEqual(x.status, .nativeFullScreen)
        XCTAssertNil(x.layer?.contents)
        try await read(false)
        try x.send(0)
        XCTAssertNil(x.layer?.contents)
        XCTAssertEqual(x.regions.count, 1)
        try x.end(nil)
        try await x.waitFor { x.regions.count == 2 }
        XCTAssertEqual(x.status, .waiting)
        try await read(true)
        try x.send(1)
        try x.end(nil)
        try await read(false)
        try await x.waitFor { x.regions.count == 3 }
        XCTAssertEqual(x.regions[0], x.regions[2])
        try x.send(0)
        try x.send(1)
        x.callbacks[2](try coverImage(CGSize(width: 1, height: 1)))
        XCTAssertNil(x.layer?.contents)
        try x.send(2)
        XCTAssertNotNil(x.layer?.contents)
        try await read(true)
        x.privacy.noScreenCapture = true
        try await read(false)
        try x.end(nil)
        try x.send(2)
        XCTAssertEqual(x.status, .noScreenCapture)
        XCTAssertNil(x.layer?.contents)
        XCTAssertEqual(x.regions.count, 3)
        XCTAssertTrue(x.copies.first === other)
        XCTAssertEqual(other.frame, initialFrame)
        XCTAssertEqual(x.copies.count, 1)
    }

    private func wake() {
        let workspace = NSWorkspace.shared
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            workspace.notificationCenter.post(name: name, object: workspace)
        }
    }

    func testWakeBurstStartsOneFreshStreamAndLeavesOtherCopyAlone() async throws {
        let x = try CoverFixture(other: true)
        defer { x.close() }
        let other = try XCTUnwrap(x.copies.first)
        let icons = try XCTUnwrap((other.contentView as? DockRootView)?.icons)
        let layers = try XCTUnwrap(icons.layer?.sublayers)
        let before = x.saved
        try await x.interrupt()
        for _ in 0..<4 { wake() }
        try await x.waitFor { x.regions.count == 2 }
        XCTAssertEqual(x.regions.first, x.regions.last)
        XCTAssertEqual(x.status, .waiting)
        try x.send(0)
        x.callbacks[1](try coverImage(CGSize(width: 4, height: 4)))
        XCTAssertNil(x.layer?.contents)
        XCTAssertEqual(x.reveals, 1)
        try x.send(1)
        XCTAssertNotNil(x.layer?.contents)
        XCTAssertEqual(x.reveals, 2)
        wake()
        x.host.dockBoundsChanged()
        try await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertEqual(x.regions.count, 2)
        XCTAssertEqual(x.copies.count, 1)
        XCTAssertTrue(x.copies.first === other)
        XCTAssertEqual(icons.layer?.sublayers, layers)
        XCTAssertEqual(x.saved, before)
    }

    func testWakeCanPrecedeTheStopCallbackButCannotRestartALiveStream() async throws {
        let x = try CoverFixture()
        defer { x.close() }
        try await x.waitFor { x.pending != nil }
        try x.send(0)
        wake()
        XCTAssertEqual(x.regions.count, 1)
        try x.end()
        try await x.waitFor { x.regions.count == 2 }
        XCTAssertNil(x.layer?.contents)
        XCTAssertEqual(x.status, .waiting)
    }

    func testStopReasonsIdleAndBothDelegateOrders() throws {
        let feed = DockCoverFrames()
        for status in [SCFrameStatus.idle, .started] {
            feed.receive(status) { XCTFail(); return nil }
            XCTAssertNil(feed.reason)
        }
        var rendered = 0
        feed.receive(.complete) { rendered += 1; return nil }
        XCTAssertEqual(rendered, 1)
        feed.receive(.stopped) { XCTFail(); return nil }
        XCTAssertEqual(feed.reason, .unavailable)
        feed.finish(streamError(.userStopped))
        feed.receive(.complete) { XCTFail(); return nil }
        XCTAssertEqual(feed.reason, .userStopped)
        let reverse = DockCoverFrames()
        reverse.finish(streamError(.failedApplicationConnectionInterrupted))
        reverse.receive(.stopped) { XCTFail(); return nil }
        XCTAssertEqual(reverse.reason, .interrupted)
        reverse.finish(streamError(.userDeclined))
        XCTAssertEqual(reverse.reason, .noAccess)
        let suspended = DockCoverFrames()
        suspended.receive(.suspended) { XCTFail(); return nil }
        XCTAssertEqual(suspended.reason, .unavailable)
        let blank = DockCoverFrames()
        blank.receive(.blank) { XCTFail(); return nil }
        blank.receive(.stopped) { XCTFail(); return nil }
        XCTAssertEqual(blank.reason, .blank)
        blank.finish(streamError(.userStopped))
        XCTAssertEqual(blank.reason, .userStopped)
        // SCStreamErrorSystemStoppedStream (macOS 15); also exercise an SDK that predates it.
        XCTAssertEqual(DockCoverStop(NSError(domain: SCStreamErrorDomain, code: -3821)), .unavailable)
    }

    func testBlankDisplayWaitsForWakeNotGeometryNoise() async throws {
        let x = try CoverFixture()
        defer { x.close() }
        try await x.waitFor { x.pending != nil }
        try x.send(0)
        try x.end(DockCoverStop.blank)
        try await x.waitFor { x.status == .interrupted }
        x.host.dockBoundsChanged()
        try await Task.sleep(nanoseconds: 450_000_000)
        XCTAssertEqual(x.regions.count, 1)
        x.screens = []
        x.host.dockBoundsChanged()
        wake() // Both notifications precede the final display snapshot.
        XCTAssertEqual(x.regions.count, 1)
        x.screens = [x.screen]
        x.host.dockBoundsChanged()
        try await x.waitFor { x.regions.count == 2 }
    }

    func testNoImplicitRestartForUnknownUserDeniedOrUnverifiedStartup() async throws {
        let cases: [(Error?, Bool, CopyStatus)] = [
            (streamError(.userStopped), true, .stopped),
            (streamError(.userDeclined), true, .accessUnavailable),
            (streamError(.missingEntitlements), true, .accessUnavailable),
            (streamError(.failedApplicationConnectionInvalid), true, .unknown),
            (NSError(domain: "other", code: SCStreamError.Code.failedApplicationConnectionInterrupted.rawValue), true, .unknown),
            (nil, true, .unknown), (streamError(.failedToStart), false, .unknown),
            (streamError(.failedApplicationConnectionInterrupted), false, .unknown)
        ]
        let fixtures = try cases.map { _ in try CoverFixture() }
        defer { fixtures.forEach { $0.close() } }
        for (x, (error, verified, expected)) in zip(fixtures, cases) {
            try await x.waitFor { x.pending != nil }
            if verified { try x.send(0) }
            try x.end(error)
            try await x.waitFor { x.status == expected && x.layer?.contents == nil }
            x.screens = []
            x.host.dockBoundsChanged()
            x.screens = [x.screen]
            x.host.dockBoundsChanged()
            x.host.retryCover(for: x.display)
        }
        wake()
        try await Task.sleep(nanoseconds: 500_000_000)
        for (x, (_, _, expected)) in zip(fixtures, cases) {
            XCTAssertEqual(x.status, expected)
            XCTAssertNil(x.layer?.contents)
            XCTAssertEqual(x.regions.count, 1)
        }
    }

    func testBackoffBudgetSurvivesShortSuccessAndManualRetryIsLocalAndSingle() async throws {
        let x = try CoverFixture()
        defer { x.close() }
        let before = x.saved
        try await x.interrupt()
        for (i, delay) in DockCoverConstants.recoveryDelays.enumerated() {
            let started = ProcessInfo.processInfo.systemUptime
            for _ in 0..<3 { wake(); x.host.dockBoundsChanged() }
            try await x.waitFor { x.regions.count == i + 2 }
            XCTAssertGreaterThanOrEqual(ProcessInfo.processInfo.systemUptime - started, Double(delay) / 1e9 - 0.01)
            if i == 1 { try x.send(i + 1) }
            try x.end()
            try await x.waitFor { x.status != .waiting && x.layer?.contents == nil }
        }
        XCTAssertEqual(x.status, .retry)
        let capped = x.regions.count
        wake()
        x.host.dockBoundsChanged()
        x.host.retryCover(for: DisplayChoice(id: UUID().uuidString, name: x.display.name, frame: x.display.frame))
        x.screens = []
        x.host.retryCover(for: x.display)
        x.screens = [x.screen]
        try await Task.sleep(nanoseconds: 1_100_000_000)
        XCTAssertEqual(x.regions.count, capped)
        let settings = DockEchoSettings.isolated(x.f.defaults, privacy: x.privacy, controller: x.host)
        let beforeWindows = Set(NSApp.windows)
        let owner = DockEchoSettingsWindow(settings: settings)
        owner.connectedDisplays = { [x.display] }
        defer { withExtendedLifetime(owner) {} }
        let window = try XCTUnwrap(NSApp.windows.first { !beforeWindows.contains($0) && $0.title == SettingsWindowText.title })
        defer { window.close() }
        window.setContentSize(SettingsWindowLayout.minimumSize)
        let ui = LaunchGroupUI(window: window)
        let sidebar = try XCTUnwrap(ui.controls(NSTableView.self).first)
        let row = try XCTUnwrap(SettingsCategory.allCases.firstIndex(of: .displays))
        sidebar.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        ui.settle()
        try ui.click(CopyStatus.retryTitle)
        XCTAssertFalse(ui.controls(NSButton.self).contains { $0.title == CopyStatus.retryTitle })
        x.host.retryCover(for: x.display)
        try await x.waitFor { x.regions.count == capped + 1 }
        XCTAssertEqual(x.status, .waiting)
        XCTAssertNil(x.layer?.contents)
        try x.send(capped)
        XCTAssertNotNil(x.layer?.contents)
        try x.end()
        try await x.waitFor { x.status == .retry }
        x.access = false
        x.host.retryCover(for: x.display)
        XCTAssertEqual(x.status, .accessUnavailable)
        XCTAssertEqual(x.regions.count, capped + 1)
        XCTAssertEqual(x.saved, before)
    }

    func testEveryGateRecheckedAfterWakeAndBeforeFirstFrame() async throws {
        let gates: [(CoverFixture) -> Void] = [
            { $0.privacy.noScreenCapture = true }, { $0.privacy.paused = true },
            { $0.privacy.presentationProtected = true }, { $0.host.copiesHidden = true },
            { $0.host.includePrimaryScreen = false }, { $0.privacy.excludeDisplay($0.key, true) },
            { DisplayPreferences(isEnabled: false).save(for: $0.key, defaults: $0.f.defaults) },
            { DisplayPreferences(hideOnOverlap: true).save(for: $0.key, defaults: $0.f.defaults) },
            { $0.access = false }, { $0.dock.visibleDock = nil }, { $0.dock.dockDisplay = nil },
            { $0.key = UUID().uuidString }, { $0.screens = [] }, { $0.screens.append($0.screen) },
            { $0.dock.visibleDock = VisibleDock(displayID: $0.dock.dockDisplay!, pid: 2, frame: $0.dock.visibleDock!.frame) }
        ]
        let fixtures = try gates.map { _ in try CoverFixture() }
        let off = try CoverFixture(enabled: false)
        defer { fixtures.forEach { $0.close() }; off.close() }
        for x in fixtures { try await x.interrupt() }
        wake()
        for (x, gate) in zip(fixtures, gates) { gate(x) }
        try await Task.sleep(nanoseconds: 550_000_000)
        XCTAssertTrue(off.regions.isEmpty)
        for (i, x) in fixtures.enumerated() {
            XCTAssertEqual(x.regions.count, 1, "gate \(i)")
            try x.send(0)
            XCTAssertNil(x.layer?.contents)
        }
        let x = try CoverFixture()
        defer { x.close() }
        try await x.interrupt()
        wake()
        try await x.waitFor { x.regions.count == 2 }
        x.access = false
        try x.send(1)
        XCTAssertNil(x.layer?.contents)
        XCTAssertEqual(x.status, .accessUnavailable)
    }

    func testDisconnectRetiresQueuedRegionReconnectUsesOnlyVerifiedNewBounds() async throws {
        let x = try CoverFixture()
        defer { x.close() }
        try await x.interrupt()
        wake()
        x.screens = []
        x.host.dockBoundsChanged()
        try await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertEqual(x.regions.count, 1)
        x.screens = [x.screen]
        let old = try XCTUnwrap(x.dock.visibleDock)
        let next = VisibleDock(displayID: old.displayID, pid: old.pid, frame: old.frame.insetBy(dx: 40, dy: 0))
        x.dock.visibleDock = next
        x.host.dockBoundsChanged()
        try await x.waitFor { x.regions.count == 2 }
        XCTAssertEqual(x.regions.last, DockCoverRegion(dock: next, display: CGDisplayBounds(next.displayID),
            settings: DockSettings(), scale: x.screen.backingScaleFactor, displayKey: x.key))
        XCTAssertNotEqual(x.regions.first, x.regions.last)
        try x.send(0)
        XCTAssertNil(x.layer?.contents)
        try x.send(1)
        XCTAssertNotNil(x.layer?.contents)
    }

    func testRevocationOnLiveStreamRetiresItEvenWhenAccessReturnsBeforeWake() async throws {
        let x = try CoverFixture()
        defer { x.close() }
        try await x.waitFor { x.pending != nil }
        try x.send(0)
        x.access = false
        x.host.dockBoundsChanged()
        XCTAssertEqual(x.status, .accessUnavailable)
        x.access = true
        try x.send(0)
        try x.end()
        wake()
        x.host.dockBoundsChanged()
        try await Task.sleep(nanoseconds: 450_000_000)
        XCTAssertNil(x.layer?.contents)
        XCTAssertEqual(x.regions.count, 1)
    }

    func testUserStopDuringHandoffWinsOverQueuedReplacement() async throws {
        let x = try CoverFixture()
        defer { x.close() }
        try await x.waitFor { x.pending != nil }
        try x.send(0)
        let old = try XCTUnwrap(x.dock.visibleDock)
        x.dock.visibleDock = VisibleDock(displayID: old.displayID, pid: old.pid, frame: old.frame.insetBy(dx: 35, dy: 0))
        x.host.dockBoundsChanged()
        XCTAssertEqual(x.regions.count, 1)
        try x.end(streamError(.userStopped))
        try await x.waitFor { x.status == .stopped }
        wake()
        x.host.dockBoundsChanged()
        XCTAssertNil(x.layer?.contents)
        XCTAssertEqual(x.regions.count, 1)
    }

    func testSlowCancellationOldDeadlineAndLateFramesCannotReplaceNewStream() async throws {
        let x = try CoverFixture()
        defer { x.close() }
        try await x.waitFor { x.pending != nil }
        try await Task.sleep(nanoseconds: 850_000_000)
        x.privacy.noScreenCapture = true
        x.privacy.noScreenCapture = false
        wake()
        XCTAssertEqual(x.regions.count, 1)
        try x.send(0)
        XCTAssertNil(x.layer?.contents)
        try x.end(streamError(.failedApplicationConnectionInterrupted))
        try await x.waitFor { x.regions.count == 2 }
        try await Task.sleep(nanoseconds: 1_300_000_000)
        XCTAssertEqual(x.status, .waiting)
        try x.send(1)
        XCTAssertNotNil(x.layer?.contents)
        try x.end()
        try await x.waitFor { x.status == .interrupted }
        wake()
        try await x.waitFor { x.regions.count == 3 }
        try await x.waitFor { x.status == .unknown }
        try x.send(2)
        XCTAssertNil(x.layer?.contents)
        try x.end()
        wake()
        x.host.dockBoundsChanged()
        try await Task.sleep(nanoseconds: 1_100_000_000)
        XCTAssertEqual(x.regions.count, 3)
    }
}
