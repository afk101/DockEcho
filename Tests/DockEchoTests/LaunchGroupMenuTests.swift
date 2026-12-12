import AppKit
import XCTest
@testable import DockEcho

@MainActor
final class LaunchGroupMenuTests: XCTestCase {
    func testMenuBarEntryIsOptInAndIndependentOfToolsAndPins() throws {
        _ = NSApplication.shared
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let host = DockEchoSettings.isolated(defaults).isolatedHost().app
        defer { host.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
        let menu = host.startCommands()
        XCTAssertFalse(menu.items.contains { $0.title == "项目启动组…" && !$0.isHidden })
        defaults.set(true, forKey: "launchGroupsEnabled")
        let item = try XCTUnwrap(menu.item(withTitle: "项目启动组…"))
        XCTAssertFalse(item.isHidden)
        defaults.set(false, forKey: "launchGroupsEnabled")
        XCTAssertTrue(item.isHidden)
    }
}

extension LaunchGroupMenuTests {
    func testStatusAndFinderShareOnePanelNoLaunchOnSelectionAndRetryOnlyMissingFile() throws {
        _ = NSApplication.shared
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let fixtures = ToolApplications()
        defer { fixtures.clean(); defaults.removePersistentDomain(forName: suite) }
        let settings = DockEchoSettings.isolated(defaults)
        let panels = settings.controller.panels
        var requests: [(bundle: URL, files: [URL])] = []
        let store = LaunchGroupStore(defaults: defaults) { files, app, config, reply in
            XCTAssertFalse(config.allowsRunningApplicationSubstitution || config.promptsUserIfNeeded)
            requests.append((app, files))
            reply(app, app == TrashMenuConstants.finderURL ? "com.apple.finder" : "example.synthetic", nil)
        }
        var presented: [NSPanel] = []
        panels.launchGroups = store
        panels.launchPanel = LaunchGroupPanel(store: store) { presented.append($0) }
        let host = settings.isolatedHost().app
        defer { host.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
        let status = host.startCommands()
        let dock = DockWindow(panels: panels)
        let before = try finderMenu(dock)
        XCTAssertNil(before.item(withTitle: LaunchGroupDefaults.menuTitle))
        defaults.set(true, forKey: LaunchGroupDefaults.enabledKey)
        store.create()
        let active = try XCTUnwrap(store.selected?.id)
        store.rename(active, to: "图书馆 · 秋季展览")
        let app = try fixtures.make("应用程序/日历")
        let editor = try fixtures.make("工作/编辑器")
        let reference = fixtures.root.appendingPathComponent("展览提纲.txt")
        let moved = fixtures.root.appendingPathComponent("暂存.txt")
        let project = fixtures.root.appendingPathComponent("秋季展览.code-workspace")
        let folder = fixtures.root.appendingPathComponent("海报", isDirectory: true)
        let other = try fixtures.make("个人/编辑器")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: project)
        try Data("原始提纲".utf8).write(to: reference)
        for target in [try LaunchTarget(.project, url: project, openWith: editor),
                       try LaunchTarget(.folder, url: folder), try LaunchTarget(.file, url: reference, openWith: editor),
                       try LaunchTarget(.application, url: app), try LaunchTarget(.application, url: other)] {
            try store.add(target, to: active)
        }
        let items = try XCTUnwrap(store.selected?.entries)
        store.setChecked(false, for: items[4].id)
        store.create()
        let second = try XCTUnwrap(store.selected?.id)
        store.rename(second, to: "日常工作")
        try open(status)
        let panel = try XCTUnwrap(presented.first)
        let ui = LaunchGroupUI(window: panel)
        panel.appearance = NSAppearance(named: .aqua)
        ui.settle()
        try ui.choose("图书馆 · 秋季展览")
        XCTAssertEqual(store.selected?.id, active)
        let finder = try finderMenu(dock)
        try open(finder)
        XCTAssertEqual(presented.count, 2)
        XCTAssertTrue(panel === presented.last)
        try ui.choose("日常工作")
        XCTAssertFalse(ui.controls(NSButton.self).contains { $0.title == "打开" })
        try ui.choose("图书馆 · 秋季展览")
        XCTAssertEqual(ui.controls(NSButton.self).filter { $0.title == "打开" }.count, 5)
        XCTAssertTrue(requests.isEmpty)
        try focusControls(ui)
        if #available(macOS 13.0, *) { XCTAssertEqual(panel.contentView?.bounds.size, LaunchGroupDefaults.panelSize) }
        try ui.capture("panel-light")
        let escape = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: "\u{1b}",
            charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        panel.sendEvent(escape)
        ui.settle()
        XCTAssertNil(panel.contentView)
        XCTAssertTrue(requests.isEmpty)
        try open(finder)
        let reopened = try XCTUnwrap(presented.last)
        XCTAssertFalse(reopened === panel)
        let launch = LaunchGroupUI(window: reopened)
        launch.settle()
        XCTAssertEqual(store.selected?.id, active)
        try FileManager.default.moveItem(at: reference, to: moved)
        try launch.click("打开这组")
        XCTAssertEqual(requests.map(\.bundle), [editor, TrashMenuConstants.finderURL, app])
        XCTAssertEqual(requests.map(\.files), [[project], [folder], []])
        XCTAssertEqual(store.status[items[2].id], .failed(.resource))
        XCTAssertNil(store.status[items[4].id])
        reopened.appearance = NSAppearance(named: .darkAqua)
        reopened.setContentSize(NSSize(width: 344, height: 484))
        launch.settle()
        try launch.capture("panel-dark")
        reopened.setContentSize(LaunchGroupDefaults.minimumSize)
        launch.settle()
        let scroll = try XCTUnwrap(launch.controls(NSScrollView.self).first)
        let doc = try XCTUnwrap(scroll.documentView)
        XCTAssertGreaterThan(doc.frame.height, scroll.contentView.bounds.height)
        XCTAssertLessThanOrEqual(doc.frame.width, scroll.contentView.bounds.width)
        try launch.capture("panel-compact")
        try FileManager.default.moveItem(at: moved, to: reference)
        try launch.click("只重试失败项")
        XCTAssertEqual(requests.count, 4)
        XCTAssertEqual(requests.last?.files, [reference])
        XCTAssertEqual(requests.last?.bundle, editor)
        XCTAssertTrue(store.candidates(.retry).isEmpty)
        let single = try XCTUnwrap(launch.controls(NSButton.self).first { $0.accessibilityLabel() == "单独打开 " + other.path })
        single.performClick(nil)
        launch.settle()
        XCTAssertEqual(requests.count, 5)
        XCTAssertEqual(requests.last?.bundle, other)
        XCTAssertFalse(store.selected!.entries[4].checked)
        defaults.set(false, forKey: LaunchGroupDefaults.enabledKey)
        launch.settle()
        XCTAssertNil(reopened.contentView)
        XCTAssertEqual(try finderMenu(dock).items.map(\.title), before.items.map(\.title))
        try open(finder)
        XCTAssertEqual(presented.count, 3)
        XCTAssertEqual(requests.count, 5)
        XCTAssertEqual(LaunchGroupStore(defaults: defaults).selected?.id, active)
    }

    private func finderMenu(_ dock: DockWindow) throws -> NSMenu {
        let item = DockItem(id: TrashMenuConstants.finderID, url: TrashMenuConstants.finderURL,
                            name: "访达", isRunning: true, kind: .app)
        dock.update(items: [item], settings: DockSettings(), on: try XCTUnwrap(NSScreen.screens.first), centerTiles: true)
        let root = try XCTUnwrap(dock.contentView as? DockRootView)
        root.layoutSubtreeIfNeeded()
        let icons = root.icons
        let location = icons.convert(NSPoint(x: icons.bounds.midX, y: icons.metrics.base / 2), to: nil)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: location, modifierFlags: [],
            timestamp: 0, windowNumber: dock.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 0))
        XCTAssertFalse(dock.isVisible)
        return try XCTUnwrap(icons.menu(for: event))
    }

    private func open(_ menu: NSMenu) throws {
        let item = try XCTUnwrap(menu.item(withTitle: LaunchGroupDefaults.menuTitle))
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item))
    }

    private func focusControls(_ ui: LaunchGroupUI) throws {
        let picker = try XCTUnwrap(ui.controls(NSPopUpButton.self).first)
        let check = try XCTUnwrap(ui.controls(NSButton.self).first { $0.title.isEmpty && !($0 is NSPopUpButton) })
        let launch = try XCTUnwrap(ui.controls(NSButton.self).first { $0.title == "打开这组" })
        ui.window.recalculateKeyViewLoop()
        var seen = Set<ObjectIdentifier>()
        var next: NSView? = picker
        while let view = next, seen.insert(ObjectIdentifier(view)).inserted { next = view.nextKeyView }
        for view in [picker, check, launch] {
            XCTAssertTrue(seen.contains(ObjectIdentifier(view)))
            XCTAssertTrue(ui.window.makeFirstResponder(view))
            XCTAssertTrue(ui.window.firstResponder === view)
        }
        ui.window.makeFirstResponder(nil)
    }
}
