import AppKit
import XCTest
@testable import DockEcho

@MainActor
final class CopyPinSwapMenuTests: XCTestCase {
    private typealias C = CopyPinSwapDefaults

    private func menu(_ copy: PinSetCopy, index: Int = 1) throws -> NSMenu {
        let menu = try XCTUnwrap(copy.icons.menu(for: copy.event(.rightMouseDown, index: index)))
        menu.update()
        return menu
    }

    private func command(_ menu: NSMenu) -> NSMenuItem? {
        menu.items.first { $0.title.hasPrefix(C.menuTitle) }
    }

    private func target(_ menu: NSMenu, _ slot: Int) throws -> NSMenuItem {
        let submenu = try XCTUnwrap(command(menu)?.submenu)
        submenu.update()
        return try XCTUnwrap(submenu.items.first { $0.title.hasPrefix("\(slot)　") })
    }

    func testRightClickUsesStoredNumbersRefreshesAllCopiesAndDoesNotLaunch() throws {
        let f = try SwapFixture()
        defer { f.clean() }
        let system = f.global.applications[0].url
        let a = try PinSetCopy(f.store, systemPin: system, running: [])
        let b = try PinSetCopy(f.store, systemPin: system, running: [])
        defer { a.host.copiesHidden = true; b.host.copiesHidden = true }
        var opened = [URL]()
        a.host.activateItem = { item, _ in opened.append(item.url) }
        a.expect(f.group.applications.dropFirst().map(\.url))
        let source = try menu(a)
        let root = try XCTUnwrap(command(source))
        XCTAssertTrue(root.isEnabled)
        XCTAssertEqual(root.title, "交换位置（当前第 2 位）")
        XCTAssertNotNil(source.item(withTitle: "Open"))
        XCTAssertNotNil(source.item(withTitle: "Show in Finder"))
        let list = try XCTUnwrap(root.submenu)
        XCTAssertEqual(list.items.first?.title, "「开发」· 共用此组的屏幕同步")
        XCTAssertTrue(list.items.allSatisfy { $0.submenu == nil && $0.keyEquivalent.isEmpty })
        XCTAssertEqual(list.items.last?.title, C.limited)
        let missing = try target(source, 1)
        XCTAssertFalse(missing.isEnabled)
        XCTAssertTrue(missing.title.contains("已失效"))
        let current = try target(source, 2)
        XCTAssertTrue(current.title.contains("当前"))
        XCTAssertEqual(current.state, .on)
        XCTAssertFalse(current.isEnabled)
        let row = try target(source, 8)
        XCTAssertTrue(row.isEnabled)
        XCTAssertEqual(row.accessibilityLabel(), "第 8 位，应用 8")
        list.performActionForItem(at: list.index(of: row))
        XCTAssertTrue(opened.isEmpty)
        var expected = f.group.applications.map(\.url)
        expected.swapAt(1, 7)
        a.expect(Array(expected.dropFirst()))
        b.expect(Array(expected.dropFirst()))
        XCTAssertEqual(f.store.active, f.global)
        XCTAssertEqual(f.defaults.attempts, 1)
        for i in [0, 1, 7] { a.host.activatePin(at: i, on: a.window.displayID) }
        XCTAssertEqual(opened, [expected[1], expected[7]])
    }

    func testScopeLongNamesAndPrivacyKeepOneLevelAndClearRetainedRows() throws {
        let f = try SwapFixture()
        defer { f.clean() }
        let long = String(repeating: "联合研发·", count: 20)
        f.store.rename(f.group.id, to: long)
        let copy = try PinSetCopy(f.store, systemPin: f.global.applications[0].url, running: [])
        defer { copy.host.copiesHidden = true }
        let privacy = PreviewPrivacy(defaults: f.defaults)
        privacy.excludeApp(f.item(7).id, true)
        let limited = try menu(copy, index: 9)
        XCTAssertEqual(command(limited)?.title, "交换位置（当前第 10 位）")
        let list = try XCTUnwrap(command(limited)?.submenu)
        let header = try XCTUnwrap(list.items.first)
        XCTAssertLessThan(header.title.count, long.count)
        XCTAssertEqual(header.toolTip, long)
        XCTAssertTrue(header.accessibilityLabel()?.contains(long) == true)
        XCTAssertFalse(list.items.contains { $0.title.hasPrefix("10　") })
        let protected = try target(limited, 8)
        XCTAssertFalse(protected.isEnabled)
        XCTAssertEqual(protected.title, "8　受保护")
        XCTAssertNil(protected.toolTip)
        f.defaults.set(true, forKey: C.wholeSet)
        XCTAssertTrue(list.items.isEmpty)
        XCTAssertNil(header.toolTip)
        XCTAssertNotEqual(header.accessibilityLabel()?.contains(long), true)
        let all = try menu(copy)
        let last = try target(all, 10)
        XCTAssertTrue(last.isEnabled)
        XCTAssertFalse(last.menu?.items.contains { $0.title == C.limited } == true)
        privacy.presentationProtected = true
        XCTAssertTrue(all.items.isEmpty)
        XCTAssertNil(last.toolTip)
        XCTAssertNil(last.representedObject)
        XCTAssertNil(last.action)
        XCTAssertTrue(last.title.isEmpty)
        XCTAssertNotEqual(last.accessibilityLabel()?.contains("应用 10"), true)
        XCTAssertNil(command(try menu(copy)))
    }

    func testPrivacyCanDiscardTheSubmenuBeforeTheParent() throws {
        let f = try SwapFixture()
        defer { f.clean() }
        let copy = try PinSetCopy(f.store, systemPin: f.global.applications[0].url, running: [])
        defer { copy.host.copiesHidden = true }
        let source = try menu(copy)
        let row = try target(source, 8)
        let list = try XCTUnwrap(row.menu)
        let header = try XCTUnwrap(list.items.first)
        // 每层菜单分别观察演示保护，不能依赖父菜单先收到通知。
        list.discardPrivateItems()
        XCTAssertNotEqual(header.accessibilityLabel()?.contains(f.group.name), true)
        XCTAssertNotEqual(row.accessibilityLabel()?.contains("应用 8"), true)
        XCTAssertNil(row.representedObject)
        XCTAssertNil(row.toolTip)
        withExtendedLifetime(source) {}
    }

    func testDetachedSubmenuRetiresWhenProtectionChanges() throws {
        let f = try SwapFixture()
        defer { f.clean() }
        let copy = try PinSetCopy(f.store, systemPin: f.global.applications[0].url, running: [])
        defer { copy.host.copiesHidden = true }
        let source = try menu(copy)
        let row = try target(source, 8)
        let list = try XCTUnwrap(row.menu)
        command(source)?.submenu = nil
        PreviewPrivacy(defaults: f.defaults).excludeApp(f.item(7).id, true)
        XCTAssertTrue(list.items.isEmpty)
        XCTAssertNil(row.toolTip)
        XCTAssertNil(row.action)
        XCTAssertNotEqual(row.accessibilityLabel()?.contains("应用 8"), true)
    }

    func testRetainedActionCannotWriteAfterAnInterruptionEvenIfRestored() throws {
        let f = try SwapFixture()
        defer { f.clean() }
        let privacy = PreviewPrivacy(defaults: f.defaults)
        func stale(line: UInt = #line, removesCopy: Bool = false, _ interrupt: (PinSetCopy) throws -> Void) throws {
            let copy = try PinSetCopy(f.store, systemPin: f.global.applications[0].url, running: [])
            defer { copy.host.copiesHidden = true }
            let source = try menu(copy)
            let row = try target(source, 8)
            let action = try XCTUnwrap(row.action)
            let receiver = try XCTUnwrap(row.target)
            try interrupt(copy)
            let attempts = f.defaults.attempts
            NSApp.sendAction(action, to: receiver, from: row)
            XCTAssertEqual(f.defaults.attempts, attempts, line: line)
            XCTAssertEqual(f.store.groups, [f.global, f.group], line: line)
            if removesCopy { XCTAssertNil(command(try menu(copy)), line: line) }
            withExtendedLifetime(source) {}
        }
        try stale { _ = try $0.finder() }
        try stale { _ in privacy.excludeApp(f.item(7).id, true); privacy.excludeApp(f.item(7).id, false) }
        try stale(removesCopy: true) { _ in privacy.presentationProtected = true; privacy.presentationProtected = false }
        try stale(removesCopy: true) { _ in privacy.paused = true; privacy.paused = false }
        try stale { _ in f.defaults.set(false, forKey: C.enabled); f.defaults.set(true, forKey: C.enabled) }
        try stale { _ in f.store.setEnabled(false); f.store.setEnabled(true) }
        try stale { _ in
            DisplayPreferences().save(for: f.key, defaults: f.defaults)
            DisplayPreferences(pinSetID: f.group.id).save(for: f.key, defaults: f.defaults)
        }
        try stale { _ in
            f.store.select(f.group.id)
            let other = f.group.applications[4]
            f.store.move(other, in: f.group.id, up: true)
            f.store.move(other, in: f.group.id, up: false)
            f.store.select(f.global.id)
        }
        try stale { _ in
            NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: NSApp)
        }
        try stale(removesCopy: true) { $0.host.copiesHidden = true }
    }

    func testFailureReportedOnSourceDisplayAndNoCommandOnSystemItems() throws {
        let f = try SwapFixture()
        defer { f.clean() }
        let copy = try PinSetCopy(f.store, systemPin: f.global.applications[0].url, running: [])
        defer { copy.host.copiesHidden = true }
        f.defaults.removeObject(forKey: C.enabled)
        XCTAssertNil(command(try menu(copy)))
        f.defaults.set(true, forKey: C.enabled)
        XCTAssertNil(command(try copy.finder()))
        var failures = [String]()
        func choose(_ change: () throws -> Void) throws {
            let source = try menu(copy)
            let row = try target(source, 8)
            let receiver = try XCTUnwrap(row.target as? CopyPinSwapMenu)
            receiver.feedback = { failures.append(ScreenGeometry.displayKey($0)) }
            let list = try XCTUnwrap(row.menu)
            try change()
            list.performActionForItem(at: list.index(of: row))
            withExtendedLifetime(source) {}
        }
        try choose { f.defaults.rejectWrites = true }
        f.defaults.rejectWrites = false
        XCTAssertEqual(f.defaults.attempts, 1)
        try choose {
            try FileManager.default.moveItem(at: f.item(7).url, to: f.apps.root.appendingPathComponent("原件"))
            _ = try f.apps.make("应用 8", identifier: f.item(7).id)
        }
        XCTAssertEqual(failures, [f.key, f.key])
        XCTAssertEqual(f.defaults.attempts, 1)
        f.store.setEnabled(false)
        XCTAssertNil(copy.icons.items[1].pin)
        XCTAssertNil(command(try menu(copy)))
    }
}
