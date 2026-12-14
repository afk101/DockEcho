import SwiftUI
import XCTest
@testable import DockEcho

@MainActor
final class LaunchGroupDockSettingsTests: XCTestCase {
    private let suite = UUID().uuidString
    private lazy var defaults = UserDefaults(suiteName: suite)!

    override func tearDown() {
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
    }

    private func render(_ store: LaunchGroupStore, compact: Bool) -> LaunchGroupUI {
        _ = NSApplication.shared
        let view = NSHostingView(rootView: LaunchGroupSettings(store: store)
            .defaultAppStorage(defaults).frame(width: compact ? 320 : 520)
            .padding(16).background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, compact ? .dark : .light))
        let window = NSPanel(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: compact ? .darkAqua : .aqua)
        window.contentView = view
        let ui = LaunchGroupUI(window: window)
        ui.settle()
        return ui
    }

    func testOptInIsSeparateAndSelectionDoesNotReplaceCatalogOrLaunch() throws {
        let store = LaunchGroupStore(defaults: defaults) { _, _, _, _ in XCTFail("Unexpected launch") }
        let ui = render(store, compact: false)
        defer { ui.window.close() }
        let toggles = ui.controls(NSSwitch.self)
        let master = try XCTUnwrap(toggles.first)
        let entry = try XCTUnwrap(toggles.dropFirst().first)
        XCTAssertFalse(entry.isEnabled)
        XCTAssertEqual(entry.state, .off)
        master.performClick(nil)
        ui.settle()
        XCTAssertTrue(entry.isEnabled)
        XCTAssertEqual(entry.state, .off)
        entry.performClick(nil)
        ui.settle()
        XCTAssertTrue(defaults.bool(forKey: "launchGroupDockEntry"))
        XCTAssertNil(defaults.data(forKey: LaunchGroupDefaults.catalogKey))
        store.create()
        let first = try XCTUnwrap(store.selected?.id)
        store.rename(first, to: "交付")
        store.create()
        let current = try XCTUnwrap(store.selected?.id)
        let catalog = defaults.data(forKey: LaunchGroupDefaults.catalogKey)
        ui.settle()
        let picker = try dockPicker(ui)
        XCTAssertEqual(picker.title, "上次所选")
        XCTAssertTrue(ui.window.makeFirstResponder(picker))
        try choose("指定：交付", in: ui)
        XCTAssertEqual(defaults.string(forKey: "launchGroupDockTarget"), first.uuidString)
        XCTAssertEqual(store.selected?.id, current)
        XCTAssertEqual(defaults.data(forKey: LaunchGroupDefaults.catalogKey), catalog)
        master.performClick(nil)
        ui.settle()
        XCTAssertFalse(entry.isEnabled)
        XCTAssertEqual(entry.state, .on)
        master.performClick(nil)
        ui.settle()
        XCTAssertEqual(try dockPicker(ui).title, "指定：交付")
        try choose("上次所选", in: ui)
        XCTAssertEqual(defaults.string(forKey: "launchGroupDockTarget") ?? "", "")
        XCTAssertEqual(store.selected?.id, current)
    }

    func testFixedTargetFollowsRenameButNeverRebindsByName() throws {
        defaults.set(true, forKey: LaunchGroupDefaults.enabledKey)
        defaults.set(true, forKey: LaunchGroupDock.enabledKey)
        let store = LaunchGroupStore(defaults: defaults)
        store.create()
        let id = try XCTUnwrap(store.selected?.id)
        defaults.set(id.uuidString, forKey: LaunchGroupDock.targetKey)
        store.rename(id, to: "上次所选")
        let ui = render(store, compact: false)
        defer { ui.window.close() }
        XCTAssertEqual(try dockPicker(ui).title, "指定：上次所选")
        store.rename(id, to: "书展交付")
        ui.settle()
        XCTAssertEqual(try dockPicker(ui).title, "指定：书展交付")
        try ui.capture("entry-light")
        store.delete(id)
        store.create()
        let replacement = try XCTUnwrap(store.selected?.id)
        store.rename(replacement, to: "书展交付")
        ui.settle()
        XCTAssertEqual(try dockPicker(ui).title, "请重新选择")
        XCTAssertEqual(defaults.string(forKey: LaunchGroupDock.targetKey), id.uuidString)
        let reopened = LaunchGroupStore(defaults: UserDefaults(suiteName: suite)!)
        let compact = render(reopened, compact: true)
        defer { compact.window.close() }
        XCTAssertEqual(try dockPicker(compact).title, "请重新选择")
        try compact.capture("entry-missing")
        let name = String(repeating: "产品体验设计·国际化", count: 7) + "🧑🏽‍💻年度复盘"
        reopened.rename(replacement, to: name)
        compact.settle()
        try choose("指定：" + name, in: compact)
        XCTAssertEqual(defaults.string(forKey: LaunchGroupDock.targetKey), replacement.uuidString)
        try compact.capture("entry-dark")
    }

    private func dockPicker(_ ui: LaunchGroupUI) throws -> NSPopUpButton {
        try XCTUnwrap(ui.controls(NSPopUpButton.self).first { $0.itemTitles.contains("上次所选") })
    }

    private func choose(_ name: String, in ui: LaunchGroupUI) throws {
        let picker = try dockPicker(ui)
        let menu = try XCTUnwrap(picker.menu)
        let row = try XCTUnwrap(menu.item(withTitle: name))
        menu.performActionForItem(at: menu.index(of: row))
        ui.settle()
    }
}
