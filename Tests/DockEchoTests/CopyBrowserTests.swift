import AppKit
import Carbon.HIToolbox
import Combine
import XCTest
@testable import DockEcho

@MainActor
final class CopyBrowserTests: XCTestCase {
    func testOnlyLiveShortcutCarriesTheDisplayAtPress() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let keys = f.makeManager(defaults: f.defaults)
        var retired = 0
        keys.onBrowseInvalidated = { retired += 1 }
        var displays = [CGDirectDisplayID]()
        var token: UUID?
        let observer = f.center.publisher(for: .dockEchoBrowseCopyRequested).sink { note in
            token = note.object as? UUID
            displays.append(note.userInfo?[ShortcutConstants.displayIDKey] as? CGDirectDisplayID ?? 0)
        }
        defer { observer.cancel() }
        keys.start()
        XCTAssertNil(keys.choices[.browseCopy])
        XCTAssertTrue(f.registrar.callbacks.isEmpty)
        keys.beginRecording(.browseCopy)
        keys.finishRecording(f.first)
        let old = try XCTUnwrap(f.registrar.callbacks[f.first])
        for display: CGDirectDisplayID? in [nil, 0, 18, 26] {
            f.display = display
            old()
        }
        XCTAssertEqual(displays, [18, 26])
        let id = try XCTUnwrap(token)
        XCTAssertTrue(keys.isCurrent(id, for: .browseCopy))
        f.defaults.set(true, forKey: PreviewPrivacyKeys.presentation)
        old()
        XCTAssertEqual(retired, 1)
        XCTAssertFalse(keys.canRecord(.browseCopy))
        XCTAssertTrue(f.registrar.callbacks.isEmpty)
        f.defaults.set(false, forKey: PreviewPrivacyKeys.presentation)
        keys.refreshAvailability()
        old()
        XCTAssertFalse(keys.isCurrent(id, for: .browseCopy))
        let restored = try XCTUnwrap(f.registrar.callbacks[f.first])
        restored()
        XCTAssertNotEqual(token, id)
        keys.stop()
        restored()
        XCTAssertEqual(retired, 2)
        XCTAssertEqual(displays, [18, 26, 26])
    }

    func testConflictsAndFailedSaveKeepFirstRegistrationAndNeverClaimDockKeys() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let domain = try XCTUnwrap(ReadOnlyShortcutDefaults(suiteName: f.suite))
        let keys = f.makeManager(defaults: domain)
        let sets = PinSetStore(defaults: domain)
        sets.setEnabled(true)
        keys.start(pinSets: sets)
        defer { keys.stop() }
        keys.beginRecording(.browseCopy)
        keys.finishRecording(f.first)
        keys.beginRecording(.toggleCopies)
        keys.finishRecording(f.second)
        keys.setPinModifiers(UInt32(controlKey | optionKey))
        let digit = try XCTUnwrap(ShortcutKey(code: UInt16(kVK_ANSI_4), flags: [.control, .option]))
        let before = Set(f.registrar.callbacks.keys)
        XCTAssertEqual(before.count, 11)
        for held in [digit, f.second] {
            keys.beginRecording(.browseCopy)
            try XCTUnwrap(f.registrar.callbacks[held])()
            XCTAssertTrue(keys.feedback[.browseCopy]?.contains("占用") == true)
        }
        let saved = try XCTUnwrap(domain.data(forKey: ShortcutAction.browseCopy.rawValue))
        domain.blocked = true
        keys.beginRecording(.browseCopy)
        keys.finishRecording(ShortcutKey(code: UInt16(kVK_ANSI_B), flags: [.control, .shift]))
        XCTAssertTrue(keys.feedback[.browseCopy]?.contains("未能保存") == true)
        keys.setEnabled(false, for: .browseCopy)
        keys.delete(.browseCopy)
        XCTAssertEqual(keys.choices[.browseCopy], ShortcutPreference(key: f.first, enabled: true))
        XCTAssertEqual(domain.data(forKey: ShortcutAction.browseCopy.rawValue), saved)
        XCTAssertEqual(Set(f.registrar.callbacks.keys), before)
        XCTAssertNil(ShortcutKey(code: UInt16(kVK_F3), flags: [.function, .control]))
        XCTAssertNil(ShortcutKey(code: UInt16(kVK_F3), flags: [.option, .control]))
        XCTAssertFalse(TransferFormat.shortcuts.contains(.browseCopy))
    }

    func testBothAxesSkipGapsPanelsInvalidAppsAndAllowUnpinnedAppsBeyondNine() throws {
        let f = ShortcutFixture()
        let apps = ToolApplications()
        defer { apps.clean(); f.cleanUp() }
        let copy = window(f)
        let screen = SampleScreen(27, NSRect(x: 0, y: 0, width: 1200, height: 1000))
        let items = try (0..<12).map { i in
            try application(apps, "Item\(i)", id: "example.copy.\(i)", runningOnly: i == 11)
        }
        let gaps: [DockItem.Kind] = [.spacer, .separator, .folder, .trash, .fileTray, .windowPins, .launchGroups, .app]
        let skipped = gaps.map { DockItem(id: "wrong", url: items[0].url, name: "其他", isRunning: false, kind: $0) }
        let icons = try XCTUnwrap((copy.contentView as? DockRootView)?.icons)
        for edge in [DockOrientation.bottom, .left, .right] {
            copy.update(items: [items[0]] + skipped + items.dropFirst(),
                        settings: DockSettings(tileSize: 32, orientation: edge), on: screen)
            copy.contentView?.layoutSubtreeIfNeeded()
            XCTAssertNil(copy.visibleIcons, "An ordered-out copy cannot take the keyboard")
            let first = try XCTUnwrap(CopySelection.first(in: icons))
            XCTAssertEqual(first.item, items[0])
            var current = first
            for expected in items.dropFirst() {
                let next = try XCTUnwrap(current.moved(in: icons, forward: true))
                XCTAssertEqual(next.item, expected)
                if edge == .bottom { XCTAssertGreaterThan(next.frame.midX, current.frame.midX) }
                else { XCTAssertLessThan(next.frame.midY, current.frame.midY) }
                current = next
            }
            XCTAssertEqual(current.moved(in: icons, forward: true)?.item, first.item)
            XCTAssertEqual(first.moved(in: icons, forward: false)?.item, items.last)
            XCTAssertTrue(current.item.runningOnly)
            XCTAssertNil(current.item.pin)
            XCTAssertTrue(current.activationItem.pin?.isInstalledApp == true)
        }
    }

    func testArrowsPageThroughFullIconsAndLostSelectionDoesNotJumpSlots() throws {
        let f = ShortcutFixture()
        let apps = ToolApplications()
        defer { apps.clean(); f.cleanUp() }
        let copy = window(f)
        let screen = SampleScreen(28, NSRect(x: 0, y: 0, width: 121, height: 240))
        let list = try (0..<12).map { try application(apps, "Item\($0)", id: "example.copy.\($0)") }
        copy.update(items: list, settings: DockSettings(), on: screen)
        copy.contentView?.layoutSubtreeIfNeeded()
        let icons = try XCTUnwrap((copy.contentView as? DockRootView)?.icons)
        XCTAssertEqual(copy.iconLayout?.overflows, true)
        let first = try XCTUnwrap(CopySelection.first(in: icons))
        XCTAssertEqual(first.item, list[0])
        var chosen = first
        for expected in list.dropFirst() {
            chosen = try XCTUnwrap(chosen.moved(in: icons, forward: true))
            XCTAssertEqual(chosen.item, expected)
            XCTAssertTrue(screen.frame.contains(chosen.frame))
            XCTAssertEqual(chosen.frame, icons.visibleAppFrame(at: try XCTUnwrap(list.firstIndex(of: expected))))
        }
        XCTAssertNil(icons.visibleAppFrame(at: 0))
        XCTAssertEqual(chosen.moved(in: icons, forward: true)?.item, first.item)
        XCTAssertEqual(first.moved(in: icons, forward: false)?.item, list.last)
        copy.update(items: Array(list.dropLast()), settings: DockSettings(), on: screen)
        XCTAssertNil(chosen.current(in: icons))
    }

    func testHidingRecentsRetiresPageControlsAndCannotRebindFocusToASystemTile() throws {
        let f = ShortcutFixture()
        let apps = ToolApplications()
        defer { apps.clean(); f.cleanUp() }
        let copy = window(f)
        let screen = SampleScreen(28, NSRect(x: 0, y: 0, width: 121, height: 240))
        let list = try (0..<8).map { try application(apps, "Item\($0)", id: "example.copy.\($0)") }
        var recent = try application(apps, "Recent")
        recent.inRecentSection = true
        let items = list + [recent]
        copy.update(items: items, settings: DockSettings(), on: screen)
        let icons = try XCTUnwrap((copy.contentView as? DockRootView)?.icons)
        let first = try XCTUnwrap(CopySelection.first(in: icons))
        let last = try XCTUnwrap(first.moved(in: icons, forward: false))
        XCTAssertEqual(last.item, recent)
        let back = try XCTUnwrap(icons.pageControls.subviews.compactMap { $0 as? NSButton }.first { $0.tag == -1 })
        XCTAssertTrue(back.isEnabled)
        let browser = CopyBrowser(icons: icons, selection: last, screen: { screen }) { _, _ in XCTFail("stale action") }
        icons.panels.browser = browser
        browser.refresh()
        let old = try XCTUnwrap(browser.contentView)
        let hidden = DockModel.contents(items, on: "A", mode: .mirror, sample: nil, recentApps: .hidden)
        copy.update(items: hidden.items, settings: DockSettings(), on: screen)
        XCTAssertNil(icons.panels.browser)
        XCTAssertFalse(back.accessibilityPerformPress())
        XCTAssertFalse(old.accessibilityPerformPress())
        XCTAssertNil(last.current(in: icons, reveal: true))
        recent.inRecentSection = false
        copy.update(items: [recent], settings: DockSettings(), on: screen)
        XCTAssertNil(last.current(in: icons, reveal: true))
        XCTAssertEqual(CopySelection.first(in: icons)?.item, recent)
    }

    func testHidingRunningSectionKeepsThePinnedFocusButRetiresTheLastPageSelection() throws {
        let f = ShortcutFixture(), apps = ToolApplications()
        defer { apps.clean(); f.cleanUp() }
        let copy = window(f)
        let screen = SampleScreen(28, NSRect(x: 0, y: 0, width: 121, height: 240))
        let items = try (0..<8).map { try application(apps, "Item\($0)", id: "example.copy.\($0)", runningOnly: $0 > 1) }
        copy.update(items: items, settings: DockSettings(), on: screen)
        let icons = try XCTUnwrap((copy.contentView as? DockRootView)?.icons)
        let first = try XCTUnwrap(CopySelection.first(in: icons))
        let last = try XCTUnwrap(first.moved(in: icons, forward: false))
        XCTAssertTrue(last.item.runningOnly && icons.page > 0)
        let hidden = DockModel.contents(items, on: "A", mode: .hidden, sample: nil)
        copy.update(items: hidden.items, settings: DockSettings(), on: screen)
        XCTAssertNil(last.current(in: icons, reveal: true))
        XCTAssertEqual(icons.page, 0)
        XCTAssertFalse(icons.pages.overflows)
        XCTAssertEqual(first.current(in: icons)?.item, first.item)
    }

    func testMoreMenuUsesFilteredModelAndRetiresOldInstallationsAndTitles() throws {
        let f = ShortcutFixture(), apps = ToolApplications()
        defer { apps.clean(); f.cleanUp() }
        let copy = window(f)
        defer { copy.close() }
        let screen = SampleScreen(28, NSRect(x: 0, y: 0, width: 52, height: 240))
        let a = try application(apps, "甲"), b = try application(apps, "乙")
        func tile(_ kind: DockItem.Kind, _ name: String) -> DockItem {
            DockItem(id: name, url: apps.root, name: name, isRunning: false, kind: kind)
        }
        let list = [a, tile(.separator, ""), tile(.folder, "私人文件"), b, tile(.trash, "Trash")]
        copy.update(items: list, settings: DockSettings(), on: screen)
        let icons = try XCTUnwrap((copy.contentView as? DockRootView)?.icons)
        XCTAssertTrue(icons.pages.usesMore)
        XCTAssertNil(icons.visibleAppFrame(at: 0))
        let menu = try XCTUnwrap(icons.moreMenu())
        XCTAssertEqual(menu.items.map(\.title), ["甲", "私人文件", "乙", "Trash"])
        icons.mouseShortcuts.actions = MouseActions()
        var activated = [URL]()
        icons.mouseShortcuts.actions.activate = { item, _ in
            if let url = item.pin?.url { activated.append(url) }
        }
        menu.performActionForItem(at: 2)
        XCTAssertEqual(activated, [b.url])
        let old = try XCTUnwrap(icons.moreMenu())
        let file = try XCTUnwrap(old.item(at: 1))
        f.defaults.set(true, forKey: PreviewPrivacyKeys.presentation)
        copy.update(items: list, settings: DockSettings(), on: screen)
        XCTAssertTrue(old.items.isEmpty)
        XCTAssertNil(file.representedObject)
        XCTAssertNil(file.action)
        XCTAssertTrue(file.title.isEmpty)
        XCTAssertEqual(icons.moreMenu()?.items.map(\.title), ["应用 1", "应用 2", "Trash"])
        XCTAssertEqual(activated, [b.url])
    }

    func testReorderPreservesInstallationButMatchingIDOrReplacedBinaryIsNotEnough() throws {
        let f = ShortcutFixture()
        let apps = ToolApplications()
        defer { apps.clean(); f.cleanUp() }
        let copy = window(f)
        let screen = SampleScreen(29, NSRect(x: 0, y: 0, width: 760, height: 420))
        let a = try application(apps, "First"), b = try application(apps, "Second")
        let icons = try XCTUnwrap((copy.contentView as? DockRootView)?.icons)
        copy.update(items: [a, b], settings: DockSettings(), on: screen)
        copy.contentView?.layoutSubtreeIfNeeded()
        let first = try XCTUnwrap(CopySelection.first(in: icons))
        let exact = first.activationItem
        XCTAssertFalse(exact.matchesPin(b.url, identifier: b.id))
        XCTAssertTrue(exact.matchesPin(a.url, identifier: a.id))
        copy.update(items: [b, a], settings: DockSettings(), on: screen)
        let moved = try XCTUnwrap(first.current(in: icons))
        XCTAssertEqual(moved.item, a)
        XCTAssertNotEqual(moved.frame, first.frame)
        copy.update(items: [b], settings: DockSettings(), on: screen)
        XCTAssertNil(first.current(in: icons))
        copy.update(items: [a], settings: DockSettings(), on: screen)
        try FileManager.default.moveItem(at: a.url.appendingPathComponent("Contents/MacOS/Sample"),
                                         to: apps.root.appendingPathComponent("Previous"))
        _ = try apps.make("First", identifier: a.id)
        XCTAssertNil(first.current(in: icons))
        XCTAssertFalse(exact.installationCurrent)
        copy.update(items: [exact], settings: DockSettings(), on: screen)
        XCTAssertNil(CopySelection.first(in: icons), "Do not upgrade an outdated pin to a new installation")
    }

    func testRetiredControlsReleaseSelectionAndCannotOpenAfterRefreshOrRemoval() throws {
        let f = ShortcutFixture()
        let apps = ToolApplications()
        defer { apps.clean(); f.cleanUp() }
        let copy = window(f)
        let screen = SampleScreen(30, NSRect(x: 0, y: 0, width: 760, height: 420))
        let a = try application(apps, "First"), b = try application(apps, "Second")
        let icons = try XCTUnwrap((copy.contentView as? DockRootView)?.icons)
        copy.update(items: [a, b], settings: DockSettings(), on: screen)
        copy.contentView?.layoutSubtreeIfNeeded()
        let first = try XCTUnwrap(CopySelection.first(in: icons))
        let browser = CopyBrowser(icons: icons, selection: first, screen: { screen }) { _, _ in
            XCTFail("A stale or unfocused control must not launch an app")
        }
        icons.panels.browser = browser
        browser.refresh()
        let old = try XCTUnwrap(browser.contentView)
        XCTAssertTrue(browser.styleMask.contains(.nonactivatingPanel))
        XCTAssertTrue(browser.ignoresMouseEvents)
        XCTAssertEqual(old.accessibilityRole(), .button)
        XCTAssertTrue(old.isAccessibilitySelected())
        XCTAssertTrue((old.accessibilityValue() as? String)?.contains("焦点色") == true)
        XCTAssertFalse(old.accessibilityPerformPress(), "Not a key window")
        copy.update(items: [b, a], settings: DockSettings(orientation: .left), on: screen)
        let refreshed = try XCTUnwrap(browser.contentView)
        XCTAssertTrue(refreshed !== old)
        XCTAssertEqual(refreshed.accessibilityLabel(), "浏览本屏副本：First")
        XCTAssertTrue(refreshed.accessibilityHelp()?.contains("上下") == true)
        copy.update(items: [b], settings: DockSettings(), on: screen)
        XCTAssertNil(icons.panels.browser)
        XCTAssertNil(browser.contentView)
        for retired in [old, refreshed] {
            XCTAssertFalse(retired.isAccessibilitySelected())
            XCTAssertFalse(retired.isAccessibilityElement())
            XCTAssertNil(retired.accessibilityLabel())
            XCTAssertFalse(retired.accessibilityPerformPress())
        }
    }

    func testWindowEntryFollowsEachEdgeAndDisappearsWhenDisabled() throws {
        let f = ShortcutFixture(), apps = ToolApplications()
        defer { apps.clean(); f.cleanUp() }
        let copy = window(f)
        let screen = SampleScreen(30, NSRect(x: 0, y: 0, width: 760, height: 420))
        let item = try application(apps, "文稿", runningOnly: true)
        let icons = try XCTUnwrap((copy.contentView as? DockRootView)?.icons)
        var previous: CopySelection?
        for (edge, direction) in [(DockOrientation.bottom, "向上"), (.left, "向右"), (.right, "向左")] {
            copy.update(items: [item], settings: DockSettings(orientation: edge), on: screen)
            if let previous {
                XCTAssertNotNil(previous.current(in: icons), "icon browsing still follows the same app")
                XCTAssertFalse(previous.stillInPlace(in: icons), "a window list may not change its origin")
            }
            let first = try XCTUnwrap(CopySelection.first(in: icons))
            XCTAssertTrue(first.stillInPlace(in: icons))
            previous = first
            let browser = CopyBrowser(icons: icons, selection: first, screen: { screen }) { _, _ in XCTFail() }
            icons.panels.browser = browser
            for enabled in [true, false] {
                f.defaults.set(enabled, forKey: ShortcutConstants.chooseKey)
                browser.refresh()
                let focus = try XCTUnwrap(browser.contentView)
                XCTAssertTrue(browser.firstResponder === focus)
                let hint = try XCTUnwrap(focus.accessibilityHelp())
                XCTAssertEqual(hint.contains(direction + "选择窗口"), enabled)
                XCTAssertTrue(hint.contains("回车打开"))
            }
            browser.dismiss()
        }
    }

    func testFinderIsBrowsableWithoutBecomingAnAllowedCustomPin() throws {
        let finder = try XCTUnwrap(LaunchTarget(copyApplication: TrashMenuConstants.finderURL))
        XCTAssertTrue(finder.isInstalledApp)
        XCTAssertFalse(PinSet(name: "编辑", applications: [finder]).valid)
        XCTAssertThrowsError(try LaunchTarget(.application, url: finder.url))
    }

    private func window(_ f: ShortcutFixture) -> DockWindow {
        _ = NSApplication.shared
        return DockWindow(defaults: f.defaults)
    }

    private func application(_ apps: ToolApplications, _ name: String, id: String = "example.copy",
                             runningOnly: Bool = false) throws -> DockItem {
        let url = try apps.make(name, identifier: id)
        return DockItem(id: id, url: url, name: name, isRunning: runningOnly, kind: .app, runningOnly: runningOnly)
    }
}
