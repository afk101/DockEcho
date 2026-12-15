import AppKit
import XCTest
@testable import DockEcho

@MainActor
final class RunningExclusionCopyTests: XCTestCase {
    func testSystemPinsSurviveStaticOnlyAndMissingOrUnplacedWindowSamples() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let pin = URL(fileURLWithPath: "/System/Applications/Messages.app")
        let extra = URL(fileURLWithPath: "/System/Applications/Notes.app")
        let pinID = DockModel.appID(for: pin), extraID = DockModel.appID(for: extra)
        let excluded: Set<String> = [pinID, extraID, TrashMenuConstants.finderID]
        let unplaced = DockWindowCounts.counts(in: [RunningSample.row(2000)], owners: [1: extraID],
                                               displays: [RunningSample.left])
        XCTAssertTrue(unplaced.unplaced.contains(extraID))
        for staticOnly in [false, true] {
            let source = DockModel.items(settings: DockSettings(staticOnly: staticOnly), urls: [extra, pin],
                                         runningIDs: excluded, defaults: defaults) { key in
                key == "persistent-apps" ? [["tile-data": ["file-data": ["_CFURLString": pin.absoluteString]]]] : []
            }
            XCTAssertEqual(source.filter(\.runningOnly).map(\.id), [extraID])
            for mode in [RunningItemMode.mirror, .local] {
                for sample in [nil, unplaced, DockWindowCounts()] {
                    let copy = DockModel.contents(source, on: "A", mode: mode, sample: sample, hiddenRunningIDs: excluded)
                    XCTAssertEqual(copy.items, source.filter { $0.id != extraID })
                    XCTAssertEqual(DockModel.contents(source, on: "A", mode: mode, sample: sample).items, source)
                }
            }
        }
    }

    func testSharedSetIsProjectedSeparatelyThroughModeChangesReconnectionAndPinning() async throws {
        let f = try OverlapFixture()
        let apps = ToolApplications()
        defer { f.close(); apps.clean() }
        let editor = try apps.make("编辑器", identifier: "test.editor")
        let peer = try apps.make("日历", identifier: "test.calendar")
        let recent = try apps.make("最近", identifier: "test.recent")
        let sets = f.host.panels.pinSets
        sets.setEnabled(true)
        sets.create()
        let shared = try XCTUnwrap(sets.active?.id)
        var builds = 0
        f.host.buildItems = { settings, _, defaults, group in
            XCTAssertEqual(group?.id, shared)
            builds += 1
            return DockModel.items(settings: settings, urls: [editor, peer],
                                   runningIDs: ["test.editor", "test.calendar"], defaults: defaults,
                                   fixed: group) { key in
                key == "recent-apps" ? [["tile-data": ["file-data": ["_CFURLString": recent.absoluteString]]]] : []
            }
        }
        f.host.applyDockSnapshot(DockSettings())
        func icons(_ screen: NSScreen) throws -> IconsView {
            let copy = try XCTUnwrap(f.copies[ScreenGeometry.displayID(screen)])
            let view = try XCTUnwrap((copy.contentView as? DockRootView)?.icons)
            XCTAssertEqual(view.items, copy.items)
            return view
        }
        let a = try icons(f.left), b = try icons(f.main)
        let original = b.items
        XCTAssertEqual(original.filter(\.runningOnly).map(\.url), [editor, peer])
        XCTAssertEqual(original.first?.id, TrashMenuConstants.finderID)
        XCTAssertTrue(original.contains { $0.url == recent })
        XCTAssertEqual(a.items, original)

        var profile = DisplayPreferences(hidesRunningApps: true, excludedRunningAppIDs: ["test.editor", "test.recent"])
        f.save(profile, f.left)
        let hidden = original.filter { $0.url != editor }
        XCTAssertEqual(a.items, hidden)
        XCTAssertEqual(b.items, original)
        XCTAssertNil(f.host.countRefresh)
        XCTAssertEqual(builds, 1)
        let untouched = try XCTUnwrap(b.layer?.sublayers)
        profile.recentApps = .hidden
        f.save(profile, f.left)
        XCTAssertEqual(a.items, hidden.filter { !$0.inRecentSection })
        XCTAssertEqual(b.items, original)
        XCTAssertEqual(b.layer?.sublayers, untouched)
        XCTAssertNil(f.host.countRefresh)
        profile.recentApps = .system
        f.save(profile, f.left)
        XCTAssertEqual(a.items, hidden)
        XCTAssertEqual(b.layer?.sublayers, untouched)
        XCTAssertEqual(builds, 1)
        profile.runningItems = .hidden
        f.save(profile, f.left)
        XCTAssertEqual(a.items, original.filter { !$0.runningOnly })
        XCTAssertNil(f.host.countRefresh)
        profile.recentApps = .hidden
        f.save(profile, f.left)
        XCTAssertEqual(a.items.map(\.kind), [.app, .separator, .trash])
        XCTAssertEqual(b.layer?.sublayers, untouched)
        profile.recentApps = .system
        f.host.readWindows = { _, _, _ in nil }
        profile.runningItems = .local
        f.save(profile, f.left)
        try await f.finish()
        XCTAssertEqual(a.items, hidden)
        XCTAssertEqual(b.items, original)
        let left = RunningSample.screen(101, ScreenGeometry.displayKey(f.left), x: -1000)
        let main = RunningSample.screen(102, ScreenGeometry.displayKey(f.main), x: 0)
        f.host.readWindows = { _, _, _ in
            DockWindowCounts.counts(in: [RunningSample.row(-700), RunningSample.row(100, pid: 2)],
                                    owners: [1: "test.editor", 2: "test.calendar"], displays: [left, main])
        }
        f.host.refreshWindowCounts()
        try await f.finish()
        XCTAssertEqual(a.items, hidden.filter { $0.url != peer })
        XCTAssertEqual(b.items, original)
        f.save(DisplayPreferences(runningItems: .hidden), f.main)
        XCTAssertEqual(b.items, original.filter { !$0.runningOnly })
        XCTAssertEqual(a.items, hidden.filter { $0.url != peer })
        f.save(DisplayPreferences(), f.main)
        profile.hidesRunningApps = false
        f.save(profile, f.left)
        XCTAssertEqual(a.items, original.filter { $0.url != peer })
        profile.hidesRunningApps = true
        profile.runningItems = .mirror
        f.save(profile, f.left)
        XCTAssertEqual(a.items, hidden)
        XCTAssertEqual(builds, 1)

        f.screens = [f.main, f.right]
        f.host.applyDockSnapshot(DockSettings())
        f.screens = [f.left, f.main, f.right]
        f.host.applyDockSnapshot(DockSettings())
        let reconnected = try icons(f.left)
        XCTAssertFalse(reconnected === a)
        XCTAssertEqual(reconnected.items, hidden)
        XCTAssertEqual(b.items, original)
        sets.add(editor, to: shared)
        XCTAssertNil(sets.issue)
        for view in [reconnected, b] {
            XCTAssertEqual(view.items.compactMap { $0.pin?.url }, [editor])
            XCTAssertEqual(view.items.filter(\.runningOnly).map(\.url), [peer])
        }
        var activated = [URL]()
        f.host.activateItem = { item, _ in activated.append(item.url) }
        f.host.activatePin(at: 0, on: ScreenGeometry.displayID(f.left))
        XCTAssertEqual(activated, [editor])
        sets.remove(try XCTUnwrap(sets.active?.applications.first), from: shared)
        XCTAssertEqual(reconnected.items, hidden)
        XCTAssertEqual(b.items, original)
        f.save(DisplayPreferences(), f.left)
        XCTAssertEqual(reconnected.items, original)
        XCTAssertEqual(b.items, original)
    }
}
