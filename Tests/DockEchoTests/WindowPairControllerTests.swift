import AppKit
import XCTest
@testable import DockEcho

@MainActor
final class WindowPairControllerTests: XCTestCase {
    private let other = MoveDisplay(id: 2, key: "neighbor",
        frame: CGRect(x: -900, y: 60, width: 900, height: 620),
        visible: CGRect(x: -900, y: 90, width: 900, height: 590))

    private func exercise(_ body: (PairFixture, PreviewPreferences, PreviewPrivacy, WindowPairController) throws -> Void) rethrows {
        _ = NSApplication.shared
        let suite = "DockEcho.WindowPair." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let f = PairFixture(), screens = [f.screen, other]
        let preferences = PreviewPreferences(defaults: defaults)
        let privacy = PreviewPrivacy(defaults: defaults) { checkMirrors in
            screens.map { screen in
                PreviewPrivacyDisplay(id: screen.key, name: screen.key,
                    frame: ScreenGeometry.cocoa(fromQuartz: screen.frame, primaryHeight: 800),
                    mirrored: checkMirrors && screen.id == 1)
            }
        }
        let pairs = WindowPairController(preferences: preferences, privacy: privacy)
        pairs.access = f.access
        pairs.displays = { screens }
        pairs.frontmost = { f.members[1].owner }
        pairs.windowID = { _ in f.members[1].target.windowID }
        pairs.idle = { true }
        pairs.present = { _ in XCTFail("unexpected notice") }
        try body(f, preferences, privacy, pairs)
    }

    private func tile(_ member: PairWindow) -> WindowInfo {
        WindowInfo(element: member.target.element, windowID: member.target.windowID,
                   pid: member.owner.pid, title: "同名", isMinimized: false)
    }

    private func prepare(_ pairs: WindowPairController, _ f: PairFixture) -> WindowPairController.Prepare? {
        pairs.menu(for: f.members[0].owner, on: 1, key: "screen") { _ in true }
    }

    private func finish(_ pairs: WindowPairController) {
        let deadline = Date().addingTimeInterval(2)
        while pairs.busy && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertFalse(pairs.busy)
    }

    func testOptInAndPrivacyBeforeLookingUpFocusOrOpeningMenu() throws {
        try exercise { f, prefs, privacy, pairs in
            pairs.access.focused = { _ in XCTFail("no focus lookup expected"); return nil }
            let info = tile(f.members[0])
            XCTAssertNil(prepare(pairs, f))
            prefs.pairEnabled = true
            for bundle in [f.members[0].owner.bundleID, f.members[1].owner.bundleID] {
                privacy.excludeApp(bundle, true)
                XCTAssertNil(prepare(pairs, f)?.command(info))
                privacy.excludeApp(bundle, false)
            }
            privacy.excludeDisplay(f.screen.key, true)
            XCTAssertNil(prepare(pairs, f)?.command(info))
            privacy.excludeDisplay(f.screen.key, false)
            privacy.hideMirrors = true
            XCTAssertNil(prepare(pairs, f)?.command(info))
            privacy.hideMirrors = false
            privacy.presentationProtected = true
            XCTAssertNil(prepare(pairs, f))
            privacy.presentationProtected = false
            privacy.paused = true
            XCTAssertNil(prepare(pairs, f))
            privacy.paused = false
            pairs.frontmost = { WindowSearchApp(pid: getpid(), bundleID: "self", name: "DockEcho") }
            XCTAssertNil(try XCTUnwrap(prepare(pairs, f)).command(info))
            XCTAssertTrue(f.writes.isEmpty)
        }
    }

    func testFocusIsCapturedBeforePanelAndNotInferredFromSelection() throws {
        try exercise { f, prefs, _, pairs in
            prefs.pairEnabled = true
            let beforePanel = try XCTUnwrap(prepare(pairs, f))
            f.focus = 2
            XCTAssertNil(beforePanel.command(tile(f.members[0])))
            f.focus = 1
            let action = try XCTUnwrap(beforePanel.command(tile(f.members[0])))
            action.run(tile(f.members[2]))
            XCTAssertFalse(pairs.busy)
            f.focus = 2
            var notices = 0
            pairs.present = { _ in notices += 1 }
            action.run(tile(f.members[0]))
            finish(pairs)
            XCTAssertEqual(notices, 1)
            XCTAssertTrue(f.writes.isEmpty)
        }
    }

    func testFastPrivacySettingsAndDesktopChangesKillRetainedAction() throws {
        try exercise { f, prefs, privacy, pairs in
            prefs.pairEnabled = true
            let info = tile(f.members[0])
            for invalidation in 0...4 {
                let action = try XCTUnwrap(prepare(pairs, f)?.command(info))
                switch invalidation {
                case 0: privacy.presentationProtected = true; privacy.presentationProtected = false
                case 1: prefs.pairEnabled = false; prefs.pairEnabled = true
                case 2: prefs.pairSide = .left; prefs.pairSide = .right
                case 3: NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
                default: privacy.paused = true; privacy.paused = false
                }
                action.run(info)
                XCTAssertFalse(pairs.busy)
                XCTAssertTrue(f.writes.isEmpty)
            }
        }
    }

    func testVerticalMenuRejectsOldOrientationBeforePlacingNewPair() throws {
        try exercise { f, prefs, _, pairs in
            prefs.pairEnabled = true
            prefs.pairSide = .top
            let info = tile(f.members[0])
            let old = try XCTUnwrap(prepare(pairs, f))
            let retained = try XCTUnwrap(old.command(info))
            prefs.pairSide = .bottom
            XCTAssertNil(old.command(info))
            retained.run(info)
            XCTAssertFalse(pairs.busy)
            XCTAssertTrue(f.writes.isEmpty)

            let menu = try XCTUnwrap(prepare(pairs, f))
            XCTAssertEqual(menu.side, .bottom)
            try XCTUnwrap(menu.command(info)).run(info)
            finish(pairs)
            XCTAssertEqual(f.frames, [f.area.half(.bottom), f.area.half(.top), f.original[2]])
        }
    }

    func testRatioChangeInvalidatesBothThePreparedAndOpenMenu() throws {
        try exercise { f, prefs, _, pairs in
            prefs.pairEnabled = true
            prefs.pairSide = .bottom
            let info = tile(f.members[0])
            let old = try XCTUnwrap(prepare(pairs, f))
            let retained = try XCTUnwrap(old.command(info))
            prefs.pairRatio = .currentTwoThirds
            XCTAssertNil(old.command(info))
            retained.run(info)
            XCTAssertFalse(pairs.busy)
            XCTAssertTrue(f.writes.isEmpty)

            let menu = try XCTUnwrap(prepare(pairs, f))
            XCTAssertEqual(menu.side.menuHelp(for: menu.ratio), "所选窗口在下方，当前窗口在上方，占约 ⅔。")
            try XCTUnwrap(menu.command(info)).run(info)
            finish(pairs)
            XCTAssertEqual(f.frames[0], CGRect(x: 0, y: 499, width: 1201, height: 240))
            XCTAssertEqual(f.frames[1], CGRect(x: 0, y: 20, width: 1201, height: 479))
            prefs.pairRatio = .halves
            try XCTUnwrap(prepare(pairs, f)?.command(info)).run(info)
            finish(pairs)
            XCTAssertEqual(f.frames, [f.area.half(.bottom), f.area.half(.top), f.original[2]])
        }
    }

    func testDisabledMenuKeepsSelectedOrientationWhenFocusUnavailable() throws {
        try exercise { f, prefs, _, pairs in
            prefs.pairEnabled = true
            pairs.frontmost = { nil }
            let panel = PreviewPanel()
            let info = tile(f.members[0])
            for (side, title) in [(PairSide.right, "与当前窗口并排"), (.left, "与当前窗口并排"),
                                  (.top, "与当前窗口上下排列（所选在上）"), (.bottom, "与当前窗口上下排列（所选在下）")] {
                prefs.pairSide = side
                _ = panel.content.show(appName: "样本", groups: [PreviewGroup(label: "本屏", windows: [info])],
                    placeholder: NSImage(), available: NSSize(width: 320, height: 200), mode: .list,
                    size: .medium, preparePair: prepare(pairs, f))
                let scroll = try XCTUnwrap(panel.content.subviews.compactMap { $0 as? NSScrollView }.first)
                let tile = try XCTUnwrap(scroll.documentView?.subviews.compactMap { $0 as? PreviewTileView }.first)
                let items = tile.windowMenu().items.filter { $0.title.hasPrefix("与当前窗口") }
                XCTAssertEqual(items.map(\.title), [title])
                XCTAssertFalse(try XCTUnwrap(items.first).isEnabled)
            }
            XCTAssertTrue(f.writes.isEmpty)
        }
    }

    func testDragChangedDisplayOrShelfStopsQueuedWrites() throws {
        for fault in 0...3 {
            try exercise { f, prefs, _, pairs in
                prefs.pairEnabled = true
                let info = tile(f.members[0])
                let action = try XCTUnwrap(prepare(pairs, f)?.command(info))
                pairs.present = { _ in }
                action.run(info)
                switch fault {
                case 0: pairs.idle = { false }
                case 1: pairs.displays = { [self.other] }
                case 2: pairs.reservations = {
                    [DockReservation(screenFrame: f.screen.frame,
                        visibleFrame: ScreenGeometry.cocoa(fromQuartz: f.screen.visible, primaryHeight: 800),
                        orientation: .right, inset: 68)]
                }
                default: pairs.frontmost = { f.members[2].owner }
                }
                finish(pairs)
                XCTAssertTrue(f.writes.isEmpty)
            }
        }
    }

    func testPairingDoesNotReplaceAnUnrelatedMoveUndoOfferOrReplay() throws {
        let undoHost = UndoHost()
        let old = MoveUndo.current
        MoveUndo.current = undoHost.undo
        defer { MoveUndo.current = old }
        undoHost.complete(try undoHost.begin())
        let ticket = try undoHost.available()
        try exercise { f, prefs, privacy, pairs in
            prefs.pairEnabled = true
            privacy.excludeDisplay("neighbor", true)
            let info = tile(f.members[0])
            let action = try XCTUnwrap(prepare(pairs, f)?.command(info))
            action.run(info)
            finish(pairs)
            XCTAssertEqual(f.frames, [f.area.half(.right), f.area.half(.left), f.original[2]])
            f.frames = f.original
            action.run(info)
            XCTAssertFalse(pairs.busy)
            XCTAssertEqual(f.frames, f.original)
            XCTAssertEqual(MoveUndo.current?.notice, .available(ticket))
        }
    }
}
