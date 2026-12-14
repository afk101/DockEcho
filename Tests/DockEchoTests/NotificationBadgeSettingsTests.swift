import SwiftUI
import XCTest
@testable import DockEcho

@MainActor
final class NotificationBadgeSettingsTests: XCTestCase {
    private let suite = UUID().uuidString
    private lazy var defaults = UserDefaults(suiteName: suite)!
    private let choices = [
        DisplayChoice(id: "A", name: "Studio Display", frame: NSRect(x: 0, y: 0, width: 1728, height: 1117)),
        DisplayChoice(id: "B", name: "会议室 · Design & Accessibility — 国际化体验评审专用显示器（右侧）",
                      frame: NSRect(x: 1728, y: 37, width: 1920, height: 1080))
    ]

    override func tearDown() {
        MainActor.assumeIsolated { defaults.removePersistentDomain(forName: suite) }
    }

    private func open(width: CGFloat, dark: Bool) -> LaunchGroupUI {
        _ = NSApplication.shared
        let host = DockController(realDock: RealDockWatcher(), defaults: defaults, present: { _ in })
        let page = DisplaySettingsPage(controller: host, displays: { [choices] in choices })
        let content = NSHostingView(rootView: VStack(alignment: .leading, spacing: SettingsWindowLayout.sectionGap) {
            Text("显示器与外观").font(.title.bold())
            page
        }.frame(width: width).padding(24)
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.settingsSearchPage, .displays)
            .environment(\.colorScheme, dark ? .dark : .light)
            .transaction { $0.disablesAnimations = true })
        let window = NSPanel(contentRect: NSRect(origin: .zero, size: content.fittingSize),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = content
        let ui = LaunchGroupUI(window: window)
        ui.settle()
        return ui
    }

    private func picker(in ui: LaunchGroupUI) throws -> NSPopUpButton {
        let target = SettingsSearchItem(key: NotificationBadgeMode.searchKey, category: .displays, section: "显示器",
                                        title: NotificationBadgeMode.title, aliases: NotificationBadgeMode.aliases, parent: nil)
        let view = try XCTUnwrap(ui.window.contentView)
        let location = try XCTUnwrap(SettingsSearchLocation(target, in: view))
        let control = try XCTUnwrap(location.control as? NSPopUpButton)
        XCTAssertTrue(location.enabled)
        XCTAssertEqual(control.itemTitles, ["数字", "仅圆点", "隐藏"])
        XCTAssertTrue(control.acceptsFirstResponder)
        return control
    }

    func testNativeChoiceSwitchesAndResetsOnlyTheSelectedScreen() throws {
        let ui = open(width: 431, dark: true)
        defer { ui.window.close() }
        let control = try picker(in: ui)
        XCTAssertTrue(ui.window.makeFirstResponder(control))
        XCTAssertTrue(ui.window.firstResponder === control)
        XCTAssertEqual(control.titleOfSelectedItem, "数字")
        try ui.choose("仅圆点")
        try ui.choose(choices[1].label(in: choices))
        XCTAssertEqual(try picker(in: ui).titleOfSelectedItem, "数字")
        try ui.choose("隐藏")
        XCTAssertEqual(DisplayPreferences.load(for: "B", defaults: defaults).notificationBadge, .hidden)
        XCTAssertEqual(DisplayPreferences.load(for: "A", defaults: defaults).notificationBadge, .dot)
        try ui.click("恢复此屏默认设置")
        XCTAssertEqual(try picker(in: ui).titleOfSelectedItem, "数字")
        let reopened = open(width: 560, dark: false)
        defer { reopened.window.close() }
        XCTAssertEqual(try picker(in: reopened).titleOfSelectedItem, "仅圆点")
    }

    func testNativeLightDarkAndLongNamesKeepTheControlInBounds() throws {
        DisplayPreferences(notificationBadge: .dot).save(for: "B", defaults: defaults)
        for dark in [false, true] {
            for width: CGFloat in [431, 560] {
                let ui = open(width: width, dark: dark)
                defer { ui.window.close() }
                let theme = dark ? "dark" : "light"
                let name = "notification-\(theme)-\(Int(width))"
                XCTAssertEqual(ui.window.contentView?.bounds.width, width + 48)
                let initial = try picker(in: ui).bounds.width
                try ui.capture(name)
                try ui.choose(choices[1].label(in: choices))
                let control = try picker(in: ui)
                XCTAssertEqual(control.titleOfSelectedItem, "仅圆点")
                XCTAssertEqual(control.bounds.width, initial)
                try ui.capture(name + "-long")
            }
        }
    }
}
