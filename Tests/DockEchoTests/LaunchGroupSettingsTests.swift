import SwiftUI
import XCTest
@testable import DockEcho

@MainActor
struct LaunchGroupUI {
    let window: NSWindow

    func settle() {
        window.contentView?.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.06))
        window.contentView?.layoutSubtreeIfNeeded()
        XCTAssertFalse(window.isVisible)
    }

    func controls<T: NSView>(_ type: T.Type) -> [T] {
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        return window.contentView.map { all($0).compactMap { $0 as? T } } ?? []
    }

    func click(_ title: String) throws {
        let buttons = controls(NSButton.self)
        let button = try XCTUnwrap(buttons.first { $0.title == title }, "\(title) in \(buttons.map(\.title))")
        XCTAssertTrue(button.isEnabled)
        button.performClick(nil)
        settle()
    }

    func capture(_ file: String) throws {
        let view = try XCTUnwrap(window.contentView)
        // An auto-hidden AppKit scrollbar can retain its former frame after a resize.
        for scroll in controls(NSScrollView.self) {
            scroll.tile()
            let frame = scroll.convert(scroll.bounds, to: view)
            XCTAssertGreaterThanOrEqual(frame.minX, 0)
            XCTAssertLessThanOrEqual(frame.maxX, view.bounds.width)
        }
        for control in controls(NSControl.self) {
            if control is NSScroller && control.isHiddenOrHasHiddenAncestor { continue }
            let frame = control.convert(control.bounds, to: view)
            XCTAssertGreaterThanOrEqual(frame.minX, 0, "\(control) at \(frame)")
            XCTAssertLessThanOrEqual(frame.maxX, view.bounds.width, "\(control) at \(frame)")
        }
        guard ProcessInfo.processInfo.environment["DOCKECHO_CAPTURE_GROUPS"] == "1" else { return }
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let bytes = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(".build/launch-groups")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try bytes.write(to: folder.appendingPathComponent(file + ".png"))
    }

    func choose(_ title: String) throws {
        let popups = controls(NSPopUpButton.self)
        for popup in popups { popup.menu?.update() }
        let menu = try XCTUnwrap(popups.compactMap(\.menu).first { $0.item(withTitle: title) != nil },
                                 "\(title) in \(popups.map(\.itemTitles))")
        let row = try XCTUnwrap(menu.item(withTitle: title))
        menu.performActionForItem(at: menu.index(of: row))
        settle()
    }
}

@MainActor
final class LaunchGroupSettingsTests: XCTestCase {
    private let fixtures = ToolApplications()
    private let suite = UUID().uuidString
    private lazy var defaults = UserDefaults(suiteName: suite)!
    private var staged = [URL]()
    private var requests = [LaunchTarget.Kind]()

    override func tearDown() {
        MainActor.assumeIsolated {
            fixtures.clean()
            defaults.removePersistentDomain(forName: suite)
        }
    }

    private func render(_ store: LaunchGroupStore, compact: Bool) -> LaunchGroupUI {
        _ = NSApplication.shared
        let view = NSHostingView(rootView: LaunchGroupSettings(store: store, choose: { kind in
            self.requests.append(kind)
            return self.staged.isEmpty ? nil : self.staged.removeFirst()
        }).defaultAppStorage(defaults).frame(width: compact ? 340 : 520)
            .padding(16).background(Color(nsColor: .windowBackgroundColor))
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

    func testNewEditEndPickRemoveAndColdReopenUsingNativeControls() throws {
        let store = LaunchGroupStore(defaults: defaults) { _, _, _, _ in XCTFail("editor must never launch") }
        let ui = render(store, compact: false)
        defer { ui.window.close() }
        let toggle = try XCTUnwrap(ui.controls(NSSwitch.self).first)
        XCTAssertEqual(toggle.state, .off)
        toggle.performClick(nil)
        ui.settle()
        XCTAssertTrue(store.enabled)
        try ui.click("新建组")
        let field = try XCTUnwrap(ui.controls(NSTextField.self).first { $0.isEditable })
        XCTAssertTrue(ui.window.makeFirstResponder(field))
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.insertText("设计走查", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        ui.window.makeFirstResponder(nil)
        ui.settle()
        XCTAssertEqual(store.selected?.name, "设计走查")
        let first = try fixtures.make("编辑器")
        let file = fixtures.root.appendingPathComponent("提纲.txt")
        try Data().write(to: file)
        staged = [file]
        try ui.choose("文件…")
        XCTAssertTrue(store.selected!.entries.isEmpty)
        staged = [file, first]
        try ui.choose("文件…")
        XCTAssertEqual(requests, [.file, .application, .file, .application])
        XCTAssertEqual(store.selected?.entries.first?.target.url, file)
        let check = try XCTUnwrap(ui.controls(NSButton.self).first { $0.title.isEmpty && !($0 is NSPopUpButton) })
        XCTAssertEqual(check.state, .on)
        XCTAssertTrue(check.isEnabled)
        XCTAssertNotNil(check.action)
        XCTAssertNotNil(check.target)
        check.performClick(nil)
        ui.settle()
        XCTAssertEqual(check.state, .off)
        XCTAssertEqual(store.selected?.entries.first?.checked, false)
        staged = [try fixtures.make("预览")]
        try ui.click("更换应用…")
        let newApp = store.selected?.entries.first?.target.application.url.lastPathComponent
        XCTAssertEqual(newApp, "预览.app")
        try ui.click("新建组")
        XCTAssertTrue(store.selected!.entries.isEmpty)
        try ui.choose("设计走查")
        let restored = LaunchGroupStore(defaults: UserDefaults(suiteName: suite)!)
        XCTAssertEqual(restored.selected?.name, "设计走查")
        XCTAssertEqual(restored.selected?.entries.first?.target.url, file)
        XCTAssertEqual(restored.selected?.entries.first?.checked, false)
        try ui.click("移除")
        XCTAssertTrue(store.selected!.entries.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    func testLongGroupAndDuplicateNamesInLightAndCompactDarkEditor() throws {
        defaults.set(true, forKey: LaunchGroupDefaults.enabledKey)
        let store = LaunchGroupStore(defaults: defaults)
        store.create()
        let group = try XCTUnwrap(store.selected)
        let name = String(repeating: "客户体验设计与研究·", count: 10) + "年终复盘"
        XCTAssertTrue(store.rename(group.id, to: name))
        let app = try fixtures.make("编辑器")
        let project = fixtures.root.appendingPathComponent("年终复盘.code-workspace")
        try Data("{}".utf8).write(to: project)
        try store.add(LaunchTarget(.project, url: project, openWith: app), to: group.id)
        for path in ["资料/参考", "初稿/参考"] {
            let url = fixtures.root.appendingPathComponent(path, isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try store.add(LaunchTarget(.folder, url: url), to: group.id)
        }
        let file = fixtures.root.appendingPathComponent("会议提纲与本季度计划.txt")
        try Data().write(to: file)
        try store.add(LaunchTarget(.file, url: file, openWith: app), to: group.id)
        store.setChecked(false, for: try XCTUnwrap(store.selected?.entries.last?.id))
        for compact in [false, true] {
            store.rename(group.id, to: compact ? name : "客户体验设计 · 年终复盘")
            let ui = render(store, compact: compact)
            defer { ui.window.close() }
            XCTAssertEqual(ui.controls(NSButton.self).filter { $0.title == "移除" }.count, 4)
            XCTAssertEqual(ui.controls(NSSwitch.self).first?.state, .on)
            try ui.capture(compact ? "settings-dark" : "settings-light")
        }
    }
}
