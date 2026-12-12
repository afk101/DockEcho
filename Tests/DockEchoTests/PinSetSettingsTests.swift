import SwiftUI
import XCTest
@testable import DockEcho

@MainActor
final class PinSetSettingsTests: XCTestCase {
    private let notes = URL(fileURLWithPath: "/System/Applications/Notes.app", isDirectory: true)
    private let editor = URL(fileURLWithPath: "/System/Applications/TextEdit.app", isDirectory: true)
    private let messages = URL(fileURLWithPath: "/System/Applications/Messages.app", isDirectory: true)
    private let systemPin = URL(fileURLWithPath: "/System/Applications/Calendar.app", isDirectory: true)

    private func render(_ store: PinSetStore, compact: Bool = false,
                        choose: @escaping () -> URL? = { nil }) -> LaunchGroupUI {
        let view = NSHostingView(rootView: PinSetSettings(store: store, choose: choose)
            .frame(width: compact ? 348 : 511)
            .padding(SettingsWindowLayout.rowInset)
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, compact ? .dark : .light))
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.appearance = NSAppearance(named: compact ? .darkAqua : .aqua)
        panel.contentView = view
        let ui = LaunchGroupUI(window: panel)
        ui.settle()
        return ui
    }

    private func rename(_ name: String, in ui: LaunchGroupUI, usingReturn: Bool) throws {
        let field = try XCTUnwrap(ui.controls(NSTextField.self).first(where: \.isEditable))
        XCTAssertTrue(ui.window.makeFirstResponder(field))
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.insertText(name, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        if usingReturn {
            ui.window.sendEvent(try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
                modifierFlags: [], timestamp: 0, windowNumber: ui.window.windowNumber, context: nil,
                characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)))
        } else { ui.window.makeFirstResponder(nil) }
        ui.settle()
    }

    private func checkFocus(_ ui: LaunchGroupUI) throws {
        let picker = try XCTUnwrap(ui.controls(NSPopUpButton.self).first)
        ui.window.recalculateKeyViewLoop()
        var focus = Set<ObjectIdentifier>()
        var next: NSView? = picker
        while let node = next, focus.insert(ObjectIdentifier(node)).inserted { next = node.nextKeyView }
        let buttons = ui.controls(NSButton.self).filter { $0.isEnabled }
        for title in ["新建工具集", "添加应用…", "删除组…", "移除", "上移", "下移"] {
            let control = try XCTUnwrap(buttons.first { $0.title == title }, title)
            XCTAssertTrue(focus.contains(ObjectIdentifier(control)), title)
            XCTAssertTrue(ui.window.makeFirstResponder(control))
            XCTAssertTrue(ui.window.firstResponder === control)
        }
        ui.window.makeFirstResponder(nil)
    }

    func testSettingsThroughMenusAndRestart() throws {
        _ = NSApplication.shared
        let env = ProcessInfo.processInfo.environment
        let phase = env["DOCKECHO_PIN_PHASE"]
        let id = env["DOCKECHO_PIN_SUITE"].flatMap(UUID.init(uuidString:)) ?? UUID()
        let suite = "DockEcho.PinTest." + id.uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { if phase != "write" { defaults.removePersistentDomain(forName: suite) } }
        let store = PinSetStore(defaults: defaults)
        let left = try PinSetCopy(store, systemPin: systemPin, running: [notes])
        let right = try PinSetCopy(store, systemPin: systemPin, running: [notes])
        defer { left.host.copiesHidden = true; right.host.copiesHidden = true }
        let app = DockEchoSettings.isolated(defaults, controller: left.host).isolatedHost().app
        let menu = app.startCommands()
        defer { app.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
        if phase != "read" {
            var choices = [notes, editor, messages, messages]
            let ui = render(store) { choices.isEmpty ? nil : choices.removeFirst() }
            defer { ui.window.close() }
            try XCTUnwrap(ui.controls(NSSwitch.self).first).performClick(nil)
            ui.settle()
            try ui.click("新建工具集")
            try rename("开发", in: ui, usingReturn: true)
            XCTAssertEqual(store.active?.name, "开发")
            try ui.click("添加应用…")
            try ui.click("添加应用…")
            try checkFocus(ui)
            let up = try XCTUnwrap(ui.controls(NSButton.self).first { $0.accessibilityLabel() == "上移 TextEdit" })
            up.performClick(nil)
            ui.settle()
            left.expect([editor, notes])
            right.expect([editor, notes])
            try ui.click("新建工具集")
            try rename("评审", in: ui, usingReturn: false)
            XCTAssertEqual(store.active?.name, "评审")
            try ui.click("添加应用…")
            try ui.click("移除")
            right.expect([])
            try ui.click("添加应用…")
            XCTAssertTrue(choices.isEmpty)
            try ui.choose("开发")
            left.expect([editor, notes])
            try PinSetCopy.choose("评审", from: menu)
            ui.settle()
            left.expect([messages])
            right.expect([messages])
            XCTAssertEqual(ui.controls(NSPopUpButton.self).first?.titleOfSelectedItem, "评审")
            try PinSetCopy.choose("跟随系统", from: left.finder())
            XCTAssertEqual(left.system, left.window.items)
            XCTAssertEqual(right.system, right.window.items)
            try PinSetCopy.choose("开发", from: right.finder())
            left.expect([editor, notes])
            right.expect([editor, notes])
            XCTAssertTrue(defaults.synchronize())
        }
        let saved = PinSetStore(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        XCTAssertEqual(saved.groups.map(\.name), ["开发", "评审"])
        XCTAssertEqual(saved.groups.last?.applications.map(\.url), [messages])
        XCTAssertEqual(saved.active?.name, "开发")
        XCTAssertEqual(saved.active?.applications.map(\.url), [editor, notes])
        XCTAssertTrue(saved.missing.isEmpty)
        left.expect([editor, notes])
        right.expect([editor, notes])
        XCTAssertEqual(try PinSetCopy.submenu(menu).item(withTitle: "开发")?.state, .on)
        print("Pin sets: \(phase ?? "combined"), PID \(ProcessInfo.processInfo.processIdentifier), \(NSScreen.screens.map(\.frame)), 开发 2 / 评审 1, 两副本一致")
        guard phase != "write" else { return }
        let ui = render(store, compact: true)
        defer { ui.window.close() }
        try ui.click("删除组…")
        try ui.click("取消")
        XCTAssertEqual(store.active?.name, "开发")
        for name in ["开发", "评审"] {
            try ui.choose(name)
            try ui.click("删除组…")
            try ui.click("确认删除")
            XCTAssertNil(store.selected)
            XCTAssertEqual(left.system, left.window.items)
            XCTAssertEqual(right.system, right.window.items)
        }
        XCTAssertTrue(PinSetStore(defaults: defaults).groups.isEmpty)
    }

    func testNativeLightAndCompactDarkWithPathBoundMarks() throws {
        _ = NSApplication.shared
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: FileTrayConstants.enabledKey)
        let store = PinSetStore(defaults: defaults)
        store.setEnabled(true)
        let screen = try XCTUnwrap(NSScreen.screens.first)
        for compact in [false, true] {
            store.create()
            let id = try XCTUnwrap(store.active?.id)
            let long = "评审 · " + String(repeating: "交互设计与体验研究 · ", count: 6) + "年终回顾"
            store.rename(id, to: compact ? long : "开发")
            let urls = compact ? [systemPin, messages] : [editor, messages, notes]
            for url in urls { store.add(url, to: id) }
            let ui = render(store, compact: compact)
            defer { ui.window.close() }
            try ui.capture("pins")
            XCTAssertEqual(ui.controls(NSButton.self).filter { $0.title == "移除" }.count, urls.count)
            let view = try XCTUnwrap(ui.window.contentView)
            XCTAssertEqual(view.bounds.width, compact ? 380 : 543)
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let theme: DockAppearance.Theme = compact ? .dark : .light
            try evidence(bitmap, "settings-" + theme.rawValue)

            let window = DockWindow(defaults: defaults)
            let messageID = DockModel.appID(for: messages)
            let settings = DockSettings(magnification: true)
            let items = DockModel.items(settings: settings, urls: [messages], runningIDs: [messageID],
                                        defaults: defaults, fixed: store.active) { _ in [] }
            XCTAssertEqual(items.compactMap { $0.pin?.url }, urls)
            window.updateBadges([messages.path: "42"])
            window.updateWindowCounts([messages.path: 2])
            let style = DockStyle(appearance: DockAppearance(theme: theme, cornerRadius: 18, showsWindowCounts: true),
                                  reduceMotion: true)
            window.update(items: items, settings: settings, on: screen, centerTiles: true, style: style)
            let root = try XCTUnwrap(window.contentView as? DockRootView)
            XCTAssertFalse(root.icons.metrics.settings.magnification)
            let shelf = try DisplayRenderingTests.raster(window, style: style)
            try evidence(shelf, "copy-" + theme.rawValue)
            // A numeric badge and window count belonging only to a different installation must disappear.
            window.updateBadges([messageID: "42"])
            window.updateWindowCounts([messageID: 2])
            let layers = try XCTUnwrap(root.icons.layer?.sublayers).filter { $0.contents != nil }
            XCTAssertTrue(layers[2].sublayers?.isEmpty ?? true)
            let unmarked = try XCTUnwrap(IconCache.raster(for: items[2], points: settings.tileSize,
                                                          scale: layers[2].contentsScale, badge: nil))
            XCTAssertTrue(try XCTUnwrap(layers[2].contents) as AnyObject === unmarked)
        }
    }

    private func evidence(_ bitmap: NSBitmapImageRep, _ name: String) throws {
        guard ProcessInfo.processInfo.environment["DOCKECHO_PIN_RENDER"] == "1" else { return }
        let output = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(".build/pin-sets-7659086458/evidence")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: output.appendingPathComponent(name + ".png"))
        print("AppKit: \(name) \(bitmap.pixelsWide) × \(bitmap.pixelsHigh)")
    }

    func testAbandonedApplicationPickerCannotAddAfterProtection() throws {
        _ = NSApplication.shared
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PinSetStore(defaults: defaults)
        store.setEnabled(true)
        store.create()
        let privacy = PreviewPrivacy(defaults: defaults)
        let ui = render(store) {
            privacy.presentationProtected = true
            privacy.presentationProtected = false
            return self.notes
        }
        defer { ui.window.close() }
        try ui.click("添加应用…")
        XCTAssertEqual(store.selected?.applications, [])
    }
}
