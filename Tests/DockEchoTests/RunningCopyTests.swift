import SwiftUI
import XCTest
@testable import DockEcho

/// Drive the real controller, preferences and unshown DockWindow; substitute only WindowServer and cover.
@MainActor final class RunningCopyTests: XCTestCase {
    func testDemandMembershipAndIndependentMarksAcrossARealCopy() async throws {
        let f = try Fixture()
        defer { f.close() }
        let host = f.host
        let copy = try XCTUnwrap(f.copy)
        let icons = try XCTUnwrap((copy.contentView as? DockRootView)?.icons)
        XCTAssertEqual(icons.items, f.items)
        host.refreshWindowCounts()
        XCTAssertNil(host.countRefresh)
        f.next(f.remote)
        f.mode(.local)
        try await f.finish()
        XCTAssertEqual(icons.items.map(\.id), ["Messages"])
        XCTAssertTrue(icons.windowCounts.isEmpty)
        f.counts(true)
        XCTAssertNil(host.countRefresh) // The same snapshot now supplies numbers too.
        XCTAssertEqual(icons.windowCounts, ["Messages": 1])
        try await f.tick(f.both)
        XCTAssertEqual(icons.items, f.items)
        XCTAssertEqual(icons.windowCounts, ["Messages": 1, "Notes": 1])
        func noteLayer() throws -> CALayer {
            try XCTUnwrap(icons.layer?.sublayers?.filter { $0.contents != nil }.last)
        }
        let note = try noteLayer()
        copy.updateBadges(["Notes": "42"])
        func bitmap() throws -> AnyObject { try XCTUnwrap(note.contents) as AnyObject }
        let red = try bitmap()
        let one = try XCTUnwrap(note.sublayers?.first)
        try await f.tick(f.twice)
        XCTAssertTrue(try noteLayer() === note)
        XCTAssertTrue(try bitmap() === red)
        XCTAssertFalse(one === note.sublayers?.first)
        XCTAssertEqual(icons.windowCounts["Notes"], 2)
        try await f.tick(f.empty)
        XCTAssertEqual(icons.items, f.items)
        XCTAssertEqual(icons.windowCounts["Notes"], 2)
        try await f.tick(f.remote)
        XCTAssertEqual(icons.items.map(\.id), ["Messages"])
        try await f.tick(nil)
        XCTAssertEqual(icons.items.map(\.id), ["Messages"])
        try await f.tick(nil)
        XCTAssertEqual(icons.items, f.items)
        XCTAssertTrue(icons.windowCounts.isEmpty)
        try await f.tick(f.both)
        XCTAssertEqual(icons.windowCounts["Notes"], 1)
        f.next(f.both, needsTopology: false)
        f.mode(.mirror)
        try await f.finish()
        XCTAssertEqual(icons.windowCounts["Notes"], 2)
        XCTAssertEqual(icons.items, f.items)
        f.counts(false)
        XCTAssertTrue(icons.windowCounts.isEmpty)
        host.refreshWindowCounts()
        XCTAssertNil(host.countRefresh)
        XCTAssertFalse(copy.isVisible)
    }

    func testHidingRunningItemsCancelsLocalSamplingButStillUpdatesPinCounts() async throws {
        let f = try Fixture()
        defer { f.close() }
        let copy = try XCTUnwrap(f.copy)
        let icons = try XCTUnwrap((copy.contentView as? DockRootView)?.icons)
        f.next(f.both)
        f.mode(.local)
        let pending = try XCTUnwrap(f.host.countRefresh)
        f.mode(.hidden)
        XCTAssertTrue(pending.isCancelled)
        await pending.value
        XCTAssertNil(f.host.countRefresh)
        XCTAssertEqual(copy.items.map(\.id), ["Messages"])
        f.next(f.both, needsTopology: false)
        f.counts(true)
        try await f.finish()
        XCTAssertEqual(icons.windowCounts["Messages"], 1)
        XCTAssertEqual(icons.items.map(\.id), ["Messages"])
        f.mode(.mirror)
        XCTAssertEqual(copy.items, f.items)
    }

    func testNativePickerFiltersTheLiveCopyButNotTheStatusMenu() async throws {
        let f = try Fixture()
        defer { f.close() }
        let settings = DockEchoSettings.isolated(f.defaults, controller: f.host)
        let app = settings.isolatedHost().app
        defer { app.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
        var opened: [String] = []
        app.runningCommands = {
            f.items.enumerated().map { index, item in
                RunningAppCommand(name: item.name, pid: pid_t(index + 1)) { opened.append(item.id) }
            }
        }
        let menu = app.startCommands()
        let page = NSHostingView(rootView: DisplaySettingsPage(controller: f.host).frame(width: 431))
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: page.fittingSize),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = page
        page.layoutSubtreeIfNeeded()
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        let mode = try XCTUnwrap(descendants(page).compactMap { $0 as? NSSegmentedControl }
            .first { $0.segmentCount == 3 && $0.label(forSegment: 1) == "本屏运行项" })
        XCTAssertEqual((0..<3).map { mode.label(forSegment: $0) }, ["镜像全部", "本屏运行项", "隐藏未固定"])
        XCTAssertEqual(mode.selectedSegment, 0)
        let copy = try XCTUnwrap(f.copy)
        XCTAssertEqual(copy.items, f.items)
        f.next(f.remote)
        mode.selectedSegment = 1
        XCTAssertTrue(mode.sendAction(mode.action, to: mode.target))
        try await f.finish()
        XCTAssertEqual(copy.items.map(\.id), ["Messages"])
        try await f.tick(f.both)
        XCTAssertEqual(copy.items, f.items)
        mode.selectedSegment = 2
        XCTAssertTrue(mode.sendAction(mode.action, to: mode.target))
        XCTAssertEqual(copy.items.map(\.id), ["Messages"])
        XCTAssertNil(f.host.countRefresh)
        menu.delegate?.menuNeedsUpdate?(menu)
        menu.update()
        let root = try XCTUnwrap(menu.item(withTitle: "全部运行应用"))
        XCTAssertTrue(root.isEnabled && !root.isHidden)
        let list = try XCTUnwrap(root.submenu)
        list.delegate?.menuNeedsUpdate?(list)
        list.update()
        let notes = try XCTUnwrap(list.item(withTitle: "Notes"))
        XCTAssertTrue(notes.isEnabled && !notes.isHidden)
        list.performActionForItem(at: list.index(of: notes))
        XCTAssertEqual(opened, ["Notes"])
        mode.selectedSegment = 0
        XCTAssertTrue(mode.sendAction(mode.action, to: mode.target))
        XCTAssertEqual(copy.items, f.items)
        XCTAssertNil(f.host.countRefresh)
        XCTAssertFalse(panel.isVisible || copy.isVisible)
    }

    func testHideThenRestoreRejectsDelayedSampleAndWaitsForCover() async throws {
        let f = try Fixture()
        defer { f.close() }
        let started = expectation(description: "one blocked read")
        let release = DispatchSemaphore(value: 0)
        let old = f.remote
        f.host.readWindows = { _, _, _ in
            started.fulfill()
            XCTAssertEqual(release.wait(timeout: .now() + 3), .success)
            return old
        }
        f.mode(.local)
        let first = try XCTUnwrap(f.host.countRefresh)
        await fulfillment(of: [started], timeout: 1)
        f.host.refreshWindowCounts() // coalesce even if the tick arrives during a slow read
        let original = try XCTUnwrap(f.copy)
        f.host.copiesHidden = true
        XCTAssertTrue(first.isCancelled)
        f.host.refreshWindowCounts()
        XCTAssertNil(f.host.countRefresh)
        f.host.copiesHidden = false
        XCTAssertNil(f.host.countRefresh)
        f.next(f.both)
        f.dock.ready(true)
        try await f.finish()
        let restored = try XCTUnwrap(f.copy)
        XCTAssertFalse(original === restored)
        release.signal()
        await first.value
        XCTAssertEqual(restored.items, f.items)
        try await f.tick(f.remote)
        XCTAssertEqual(restored.items.map(\.id), ["Messages"])
        f.dock.ready(false)
        f.host.refreshWindowCounts()
        XCTAssertNil(f.host.countRefresh)
    }
}

@MainActor private final class Fixture {
    let suite = UUID().uuidString
    let defaults: UserDefaults
    let host: DockController
    let dock: SampleDock
    let key: String
    private(set) var copy: DockWindow?
    let items = ["Messages", "Notes"].map {
        DockItem(id: $0, url: URL(fileURLWithPath: "/System/Applications/\($0).app"),
                 name: $0, isRunning: true, kind: .app, runningOnly: $0 == "Notes")
    }
    let empty: DockWindowCounts, remote: DockWindowCounts, both: DockWindowCounts, twice: DockWindowCounts

    init() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let id = ScreenGeometry.displayID(screen)
        key = ScreenGeometry.displayKey(screen)
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        for other in NSScreen.screens.dropFirst() {
            DisplayPreferences(isEnabled: false).save(for: ScreenGeometry.displayKey(other), defaults: defaults)
        }
        defaults.set(true, forKey: "includePrimaryScreen")
        let displays = [RunningSample.screen(id, key, x: 0), RunningSample.screen(12345, "other", x: 1000)]
        let pin = RunningSample.row(10, pid: 2), a = RunningSample.row(90), b = RunningSample.row(1100)
        empty = RunningSample.read([], displays: displays)
        remote = RunningSample.read([pin, b], displays: displays)
        both = RunningSample.read([pin, a, b], displays: displays)
        twice = RunningSample.read([pin, a, RunningSample.row(510)], displays: displays)
        dock = SampleDock(id: id)
        var created: ((DockWindow) -> Void)?
        host = DockController(realDock: dock, defaults: defaults, cover: dock) { created?($0) }
        created = { [weak self] in self?.copy = $0 }
        host.readWindows = { _, _, _ in XCTFail("unexpected sample"); return nil }
        host.observeDisplayPreferences()
        host.applyDockSnapshot(DockSettings(), items: items)
        dock.ready(true)
    }

    func mode(_ mode: RunningItemMode) {
        DisplayPreferences(runningItems: mode).save(for: key, defaults: defaults)
    }

    func counts(_ enabled: Bool) {
        DockAppearance(showsWindowCounts: enabled).save(defaults: defaults)
    }

    func next(_ result: DockWindowCounts?, needsTopology: Bool = true) {
        host.readWindows = { [key] _, displays, shelves in
            XCTAssertTrue(shelves.isEmpty)
            XCTAssertFalse(Thread.isMainThread)
            XCTAssertEqual(displays.contains { $0.key == key }, needsTopology)
            return result
        }
    }

    func finish() async throws {
        let task = try XCTUnwrap(host.countRefresh)
        await task.value
        XCTAssertNil(host.countRefresh)
    }

    func tick(_ result: DockWindowCounts?) async throws {
        next(result)
        host.refreshWindowCounts()
        try await finish()
    }

    func close() {
        host.copiesHidden = true
        defaults.removePersistentDomain(forName: suite)
    }
}
