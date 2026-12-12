import AppKit
import Carbon.HIToolbox
import XCTest
@testable import DockEcho

/// Production commands on a hidden DockWindow. Only the explicitly started,
/// nonactivating test receiver can be passed to the live AX reader.
@MainActor
final class MenuSearchDeliveryTests: XCTestCase {
    private func menu(_ host: MenuHost) -> (AppDelegate, NSMenu, DockWindow) {
        let settings = DockEchoSettings.isolated(host.f.defaults, privacy: host.privacy)
        let delegate = AppDelegate(settings: settings, notifications: host.f.center, menuSearch: host.search,
                                   permissionState: { (true, false) })
        let status = delegate.startCommands()
        return (delegate, status, DockWindow(panels: settings.controller.panels))
    }

    private func rightClick(_ dock: DockWindow, _ item: DockItem, on screen: NSScreen) throws -> NSMenu {
        dock.update(items: [item], settings: DockSettings(), on: screen, centerTiles: true)
        let root = try XCTUnwrap(dock.contentView as? DockRootView)
        root.layoutSubtreeIfNeeded()
        let view = root.icons
        let point = view.convert(NSPoint(x: view.bounds.midX, y: view.metrics.base / 2), to: nil)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [],
            timestamp: 0, windowNumber: dock.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 0))
        XCTAssertFalse(dock.isVisible)
        return try XCTUnwrap(view.menu(for: event))
    }

    private func select(_ menu: NSMenu) throws {
        let row = try XCTUnwrap(menu.item(withTitle: MenuSearchDefaults.menuTitle))
        XCTAssertFalse(row.isHidden)
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(row.action), to: row.target, from: row))
    }

    func testStatusAndCopyReadOwnedAXMenuWithoutInvokingAnyCommand() throws {
        let receiver = try MenuSearchReceiver()
        var finished = false
        defer { if !finished { receiver.finish() } }
        let host = try MenuHost(nativeReader: true)
        defer { host.stop() }
        let process = try XCTUnwrap(NSRunningApplication(processIdentifier: receiver.pid))
        let url = MenuSearchReceiver.folder.appendingPathComponent("MenuReceiver.app", isDirectory: true)
        let sample = DockItem(id: "org.example.DockEcho.MenuReceiver", url: url, name: "绘图", isRunning: true, kind: .app)
        XCTAssertEqual(process.bundleIdentifier, sample.id)
        XCTAssertEqual(process.bundleURL?.standardizedFileURL.path, url.standardizedFileURL.path)
        let app = WindowSearchApp(pid: receiver.pid, bundleID: sample.id, name: sample.name, process: process)
        let search = host.search
        // Do not activate the receiver to give it .regular eligibility.
        var consulted = 0
        search.frontmost = { consulted += 1; return app }
        search.owner = { $0 == sample ? app : nil }
        search.current = { target in
            target.pid == receiver.pid && target.process == process && !process.isTerminated
                && NSRunningApplication(processIdentifier: target.pid) == process
        }
        search.hasAccess = { AXIsProcessTrusted() }
        let (delegate, status, dock) = menu(host)
        defer { delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
        let before = try rightClick(dock, sample, on: host.screen)
        XCTAssertNil(before.item(withTitle: MenuSearchDefaults.menuTitle))
        host.enable()
        let icon = try rightClick(dock, sample, on: host.screen)
        XCTAssertEqual(icon.items.filter { $0.title == MenuSearchDefaults.menuTitle }.count, 1)
        XCTAssertNil(search.panel)
        XCTAssertEqual(consulted, 0)
        let previous = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 240, height: 80), styleMask: .titled,
                                backing: .buffered, defer: true)
        let input = NSTextField(string: "原来的文字")
        previous.contentView = input
        XCTAssertTrue(previous.makeFirstResponder(input))
        let editor = previous.firstResponder
        for (index, menu) in [status, icon].enumerated() {
            try select(menu)
            let panel = try host.loaded()
            XCTAssertEqual(consulted, 1, "Icon lookup must never use the frontmost app")
            XCTAssertEqual(panel.filtered.count, 6)
            XCTAssertFalse(panel.filtered.contains { $0.path.contains("保密") })
            XCTAssertEqual(panel.scope.stringValue, "绘图")
            if index == 0 { try drawMenuView(try XCTUnwrap(panel.contentView), name: "commands-light", dark: false) }
            try panel.type("导出")
            XCTAssertEqual(panel.filtered.map(\.shortcut), ["⇧⌘E", "⌃⌥E", "⌃⌥⇧⌘P"])
            XCTAssertEqual(panel.filtered.prefix(2).map(\.path), ["文件 › 图像 › 导出…", "文件 › 文本 › 导出…"])
            XCTAssertEqual(panel.filtered.map(\.availability), ["可用", "已停用", "可用"])
            try panel.press(kVK_DownArrow)
            if index == 1 { try drawMenuView(try XCTUnwrap(panel.contentView), name: "commands-dark", dark: true) }
            try panel.press(kVK_Return)
            XCTAssertTrue(panel === search.panel)
            try panel.press(kVK_ANSI_C)
            XCTAssertEqual(host.board.string(forType: .string), "⌃⌥E")
            try panel.type("保密文档")
            XCTAssertTrue(panel.filtered.isEmpty)
            if index == 0 {
                try panel.press(kVK_Escape)
                XCTAssertTrue(previous.firstResponder === editor)
                XCTAssertEqual((editor as? NSTextView)?.string, "原来的文字")
                search.frontmost = { XCTFail("Unexpected fallback"); return nil }
            } else {
                try panel.type("图像")
                XCTAssertFalse(panel.filtered.isEmpty)
                receiver.finish()
                finished = true
                try host.wait { search.panel == nil }
            }
            XCTAssertNil(search.panel)
            XCTAssertEqual(panel.query.stringValue, "")
            XCTAssertTrue(panel.filtered.isEmpty)
            XCTAssertFalse(panel.isVisible || previous.isVisible)
        }
        let saved = host.f.defaults.persistentDomain(forName: host.f.suite) ?? [:]
        XCTAssertEqual(Set(saved.keys), [MenuSearchDefaults.enabled])
        print("菜单栏及副本：2 次独立读取，原输入框不变，独立粘贴板 ⌃⌥E，进程退出已清空；仅保存开关")
    }

    func testRightClickPinsInstallationAndRejectsRelaunchOrReplacement() throws {
        let host = try MenuHost()
        defer { host.stop() }
        let fixtures = ToolApplications()
        defer { fixtures.clean() }
        let name = "示例应用", id = host.b.bundleID
        let url = try fixtures.make(name, identifier: id)
        let item = DockItem(id: id, url: url, name: name, isRunning: true, kind: .app)
        let (delegate, status, dock) = menu(host)
        defer { delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
        let search = host.search
        var target = host.b
        search.owner = { _ in target }
        host.enable()
        let menu = try rightClick(dock, item, on: host.screen)
        try select(status)
        let first = try host.loaded()
        XCTAssertEqual(first.scope.stringValue, host.a.name)
        try first.type("文件")
        try select(menu)
        let second = try host.loaded()
        XCTAssertTrue(first.filtered.isEmpty && first.query.stringValue.isEmpty)
        XCTAssertEqual(second.scope.stringValue, host.b.name)
        XCTAssertEqual(second.filtered.map(\.name), [host.b.name])
        host.privacy.presentationProtected = true
        XCTAssertNil(search.panel)
        XCTAssertTrue(second.filtered.isEmpty)
        XCTAssertEqual(menu.items.count, 0)
        XCTAssertTrue(try XCTUnwrap(status.item(withTitle: MenuSearchDefaults.menuTitle)).isHidden)
        XCTAssertNil(try rightClick(dock, item, on: host.screen).item(withTitle: MenuSearchDefaults.menuTitle))
        host.privacy.presentationProtected = false
        let retained = try rightClick(dock, item, on: host.screen)
        target = WindowSearchApp(pid: 35, bundleID: id, name: host.b.name)
        try select(retained)
        XCTAssertNil(search.panel)
        target = host.b
        try FileManager.default.moveItem(at: url, to: fixtures.root.appendingPathComponent("old.app"))
        _ = try fixtures.make(name, identifier: id)
        try select(retained)
        XCTAssertNil(search.panel)
        host.enable(false)
        XCTAssertNil(try rightClick(dock, item, on: host.screen).item(withTitle: MenuSearchDefaults.menuTitle))
    }
}
