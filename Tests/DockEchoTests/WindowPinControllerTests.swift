import AppKit
import Carbon.HIToolbox
import XCTest
@testable import DockEcho

/// Mutable AX observations live off main; only synthetic PIDs and screens are ever returned.
final class PinWindows {
    let app = WindowSearchApp(pid: 97, bundleID: "sample.editor", name: "编辑器")
    let elements = (1...7).map { AXUIElementCreateApplication(pid_t($0)) }
    private let lock = NSLock()
    private var frames: [NSRect?]
    private var listed: [AXUIElement]
    private var live = true
    var beforeRead: (() -> Void)?
    var beforeTitle: ((Int) -> Void)?

    init(_ bounds: NSRect) {
        frames = Array(repeating: bounds, count: elements.count)
        listed = elements
    }

    func pin(_ index: Int) -> WindowPin { WindowPin(app: app, element: elements[index]) }
    func close(_ index: Int) { lock.withLock { listed.removeAll { CFEqual($0, elements[index]) } } }
    func quit() { lock.withLock { live = false } }
    func move(_ index: Int, to frame: NSRect?) { lock.withLock { frames[index] = frame } }

    var access: WindowPinAccess {
        WindowPinAccess(current: { [self] _ in lock.withLock { live } }, windows: { [self] _ in
            beforeRead?()
            return lock.withLock { listed }
        }, frame: { [self] element, _, _ in lock.withLock { frames[elements.firstIndex(of: element)!] } },
        title: { [self] element in beforeTitle?(elements.firstIndex(of: element)!); return "同名标题" }, minimized: { _ in true })
    }
}

@MainActor
final class PinHost {
    let suite = "DockEcho.WindowPinSession." + UUID().uuidString
    let defaults: UserDefaults
    let screen: NSScreen
    let local: PreviewPrivacyDisplay
    let remote: PreviewPrivacyDisplay
    let privacy: PreviewPrivacy
    let windows: PinWindows
    var trusted = true
    var focused = [WindowInfo]()
    var repeatAllowed: (() -> Bool)?
    lazy var controller = WindowPinController(defaults: defaults, privacy: privacy, access: windows.access,
        authorized: { [weak self] in self?.trusted == true },
        present: { panel in panel.contentView?.layoutSubtreeIfNeeded(); XCTAssertFalse(panel.isVisible) },
        focus: { [weak self] window, allowed in
            guard allowed() else { return }
            self?.focused.append(window)
            self?.repeatAllowed = allowed
        })

    init() throws {
        _ = NSApplication.shared
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.set(true, forKey: WindowPinDefaults.enabled)
        screen = try XCTUnwrap(NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) })
        local = PreviewPrivacyDisplay(id: ScreenGeometry.displayKey(screen), name: "同名", frame: screen.frame)
        remote = PreviewPrivacyDisplay(id: "remote", name: "同名", frame: screen.frame.offsetBy(dx: screen.frame.width, dy: 0))
        privacy = PreviewPrivacy(defaults: defaults) { [local, remote] _ in [local, remote] }
        windows = PinWindows(remote.frame)
    }

    func stop() {
        controller.reset()
        defaults.removePersistentDomain(forName: suite)
    }

    func wait(_ test: () -> Bool) {
        let end = Date().addingTimeInterval(2)
        while !test() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(test())
    }

    func loaded() throws -> WindowPinPanel {
        let panel = try XCTUnwrap(controller.panel)
        wait { panel.status.stringValue != "正在确认窗口…" }
        return panel
    }

    func save(_ index: Int, name: String) throws {
        controller.show(on: screen, edit: windows.pin(index))
        let editor = try loaded()
        XCTAssertNotNil(editor.editing)
        try editor.typeAlias(name)
        try editor.press(kVK_Return)
        wait { self.controller.panel == nil }
    }
}

@MainActor
final class WindowPinControllerTests: XCTestCase {
    func testAddEditOpenRemoteAndRemoveInMemoryOnly() throws {
        let host = try PinHost()
        defer { host.stop() }
        try host.save(0, name: "")
        try host.save(1, name: "第二份")
        let controller = host.controller
        controller.show(on: host.screen)
        let list = try host.loaded()
        XCTAssertEqual(list.rows.map(\.result.window.title), ["同名标题", "第二份"])
        try list.press(kVK_DownArrow)
        try list.press(kVK_ANSI_E, command: true)
        let rename = try host.loaded()
        XCTAssertEqual(rename.alias.stringValue, "第二份")
        try rename.typeAlias("项目甲")
        try rename.press(kVK_Return)
        host.wait { controller.panel == nil }
        XCTAssertEqual(controller.pins.entries.map(\.alias), ["", "项目甲"])
        controller.show(on: host.screen, fromCopy: true)
        let reopened = try host.loaded()
        XCTAssertEqual(reopened.rows.map(\.result.source), ["remote", "remote"])
        try reopened.press(kVK_DownArrow)
        try reopened.press(kVK_Return)
        host.wait { host.focused.count == 1 }
        XCTAssertTrue(CFEqual(try XCTUnwrap(host.focused.first).element, host.windows.elements[1]))
        XCTAssertTrue(try XCTUnwrap(host.focused.first).isMinimized)
        XCTAssertTrue(try XCTUnwrap(host.repeatAllowed)())
        host.privacy.paused = true
        host.privacy.paused = false
        XCTAssertFalse(try XCTUnwrap(host.repeatAllowed)())
        controller.show(on: host.screen)
        let list2 = try host.loaded()
        try list2.press(kVK_Delete, command: true)
        let remaining = try host.loaded()
        XCTAssertEqual(remaining.rows.map(\.pin.alias), ["项目甲"])
        host.defaults.set(false, forKey: WindowPinDefaults.onCopies)
        controller.show(on: host.screen, fromCopy: true)
        XCTAssertNil(controller.panel)
        controller.show(on: host.screen)
        XCTAssertEqual(try host.loaded().rows.count, 1)
        let persisted = try XCTUnwrap(host.defaults.persistentDomain(forName: host.suite))
        XCTAssertEqual(Set(persisted.keys), [WindowPinDefaults.enabled, WindowPinDefaults.onCopies, PreviewPrivacyKeys.paused])
        let second = WindowPinController(defaults: host.defaults, privacy: host.privacy)
        XCTAssertTrue(second.pins.entries.isEmpty)
        host.defaults.set(false, forKey: WindowPinDefaults.enabled)
        XCTAssertNil(controller.panel)
        XCTAssertTrue(controller.pins.entries.isEmpty)
    }

    func testRestrictionsClearOldContentAndLeaveOnlySafeExplanations() throws {
        let host = try PinHost()
        defer { host.stop() }
        try host.save(0, name: "仅本人可见")
        let controller = host.controller
        controller.show(on: host.screen, edit: host.windows.pin(0))
        let editor = try host.loaded()
        XCTAssertFalse(editor.alias.stringValue.isEmpty)
        host.privacy.paused = true
        XCTAssertNil(controller.panel)
        XCTAssertTrue(editor.alias.stringValue.isEmpty)
        func blocked(_ message: String) throws {
            controller.show(on: host.screen)
            let panel = try host.loaded()
            XCTAssertTrue(panel.status.stringValue.contains(message), panel.status.stringValue)
            XCTAssertEqual(panel.table.numberOfRows, 0)
            XCTAssertTrue(panel.alias.stringValue.isEmpty)
            XCTAssertNil(panel.editing)
            XCTAssertTrue(panel.rows.isEmpty)
        }
        try blocked("暂停")
        host.privacy.paused = false
        host.privacy.excludeApp(host.windows.app.bundleID, true)
        try blocked("受限")
        host.privacy.excludeApp(host.windows.app.bundleID, false)
        host.privacy.excludeDisplay(host.remote.id, true)
        try blocked("受限")
        host.privacy.excludeDisplay(host.remote.id, false)
        host.privacy.excludeDisplay(host.local.id, true)
        try blocked("此屏幕")
        host.privacy.excludeDisplay(host.local.id, false)
        host.trusted = false
        try blocked("辅助功能")
        host.trusted = true
        controller.show(on: host.screen)
        let list = try host.loaded()
        XCTAssertEqual(list.rows.first?.pin.alias, "仅本人可见")
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        XCTAssertNil(controller.panel)
        XCTAssertTrue(list.rows.isEmpty)
        XCTAssertTrue(controller.pins.entries.isEmpty)
        try blocked("切换桌面")
    }

    func testClosedWindowReleasesCapacityAndOldSelectionDoesNotOpenAnother() throws {
        let host = try PinHost()
        defer { host.stop() }
        for i in 0..<WindowPinDefaults.capacity { try host.save(i, name: "第\(i)份") }
        let controller = host.controller
        controller.show(on: host.screen, edit: host.windows.pin(6))
        XCTAssertTrue(try host.loaded().status.stringValue.contains("请先取消"))
        host.windows.close(0)
        try host.save(6, name: "新窗口")
        XCTAssertEqual(controller.pins.entries.count, WindowPinDefaults.capacity)
        controller.show(on: host.screen)
        let list = try host.loaded()
        host.windows.close(1)
        try list.press(kVK_Return)
        XCTAssertTrue(try host.loaded().status.stringValue.contains("关闭"))
        XCTAssertTrue(host.focused.isEmpty)
        host.windows.quit()
        controller.show(on: host.screen)
        XCTAssertTrue(try host.loaded().rows.isEmpty)
        XCTAssertTrue(controller.pins.entries.isEmpty)
    }

    func testQueuedFocusAndAliasChangesCannotSurviveRevocation() throws {
        for mode in ["exclude", "access", "space", "disable", "move", "save"] {
            let host = try PinHost()
            defer { host.stop() }
            try host.save(0, name: "个人资料")
            let controller = host.controller
            controller.show(on: host.screen, edit: mode == "save" ? host.windows.pin(0) : nil)
            let panel = try host.loaded()
            if mode == "save" { try panel.typeAlias("不应写入") }
            let start = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0)
            host.windows.beforeRead = {
                start.signal()
                XCTAssertEqual(resume.wait(timeout: .now() + 2), .success)
            }
            try panel.press(kVK_Return)
            XCTAssertEqual(start.wait(timeout: .now() + 1), .success)
            switch mode {
            case "exclude": host.privacy.excludeApp(host.windows.app.bundleID, true)
            case "access": host.trusted = false
            case "space": NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
            case "disable": host.defaults.set(false, forKey: WindowPinDefaults.enabled)
            case "move": host.windows.move(0, to: host.local.frame)
            default: host.privacy.paused = true
            }
            resume.signal()
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            XCTAssertTrue(host.focused.isEmpty)
            XCTAssertFalse(controller.pins.entries.contains { $0.alias == "不应写入" })
            XCTAssertTrue(panel.rows.isEmpty)
            XCTAssertTrue(panel.alias.stringValue.isEmpty)
        }
    }

    func testSourceChangesDuringSlowReadAndWhilePanelOpen() throws {
        let host = try PinHost()
        defer { host.stop() }
        try host.save(0, name: "别名")
        try host.save(1, name: "")
        host.privacy.excludeDisplay(host.local.id + "-other", true)
        host.windows.beforeTitle = { [weak host] index in
            if index == 1 { host?.windows.move(0, to: nil) }
        }
        host.controller.show(on: host.screen)
        let list = try host.loaded()
        XCTAssertEqual(list.rows.map(\.result.window.title), ["同名标题"])
        host.windows.move(1, to: nil)
        host.wait { host.controller.panel == nil }
        XCTAssertTrue(list.rows.isEmpty)
    }
}
