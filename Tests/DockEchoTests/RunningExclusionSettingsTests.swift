import SwiftUI
import XCTest
@testable import DockEcho

@MainActor
final class RunningExclusionSettingsTests: XCTestCase {
    private let suite = UUID().uuidString
    private lazy var defaults = UserDefaults(suiteName: suite)!
    private let screens = [
        DisplayChoice(id: UUID().uuidString, name: "主显示器", frame: NSRect(x: 0, y: 0, width: 1728, height: 1117)),
        DisplayChoice(id: UUID().uuidString, name: "工作显示器", frame: NSRect(x: 1728, y: 0, width: 1920, height: 1080))
    ]

    override func tearDown() {
        MainActor.assumeIsolated { defaults.removePersistentDomain(forName: suite) }
    }

    private func pressSpace(_ button: NSButton, in ui: LaunchGroupUI) throws {
        let window = ui.window
        XCTAssertTrue(window.makeFirstResponder(button))
        XCTAssertTrue(window.firstResponder === button)
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [],
                timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: " ",
                charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49))
            window.sendEvent(event)
        }
        ui.settle()
    }

    func testSettingsHostOffersKeyboardOptInAndConcealsEditorDuringProtection() throws {
        _ = NSApplication.shared
        let settings = DockEchoSettings.isolated(defaults)
        let before = Set(NSApp.windows)
        let owner = DockEchoSettingsWindow(settings: settings)
        defer { withExtendedLifetime(owner) {} }
        let window = try XCTUnwrap(NSApp.windows.first { !before.contains($0) && $0.title == SettingsWindowText.title })
        defer { window.close() }
        let ui = LaunchGroupUI(window: window)
        let sidebar = try XCTUnwrap(ui.controls(NSTableView.self).first)
        let row = try XCTUnwrap(SettingsCategory.allCases.firstIndex(of: .displays))
        sidebar.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        ui.settle()
        let toggle = try XCTUnwrap(ui.controls(NSButton.self).first { $0.title == "隐藏指定运行项" })
        XCTAssertEqual(toggle.accessibilityLabel(), "隐藏指定运行项")
        XCTAssertEqual(toggle.state, .off)
        try pressSpace(toggle, in: ui)
        let key = try XCTUnwrap(DisplayChoice.connected().first?.id)
        XCTAssertTrue(DisplayPreferences.load(for: key, defaults: defaults).hidesRunningApps)
        settings.privacy.presentationProtected = true
        ui.settle()
        XCTAssertNil(toggle.window)
        sidebar.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        ui.settle()
        XCTAssertTrue(ui.controls(NSButton.self).allSatisfy { $0.title != "隐藏指定运行项" && $0.title != "添加应用…" })
        XCTAssertTrue(DisplayPreferences.load(for: key, defaults: defaults).hidesRunningApps)
    }

    func testDelayedSelectionCannotCrossDisplayChangesProtectionOrReset() throws {
        let model = DisplaySettingsModel(defaults: defaults, displays: screens)
        let a = screens[0], b = screens[1]
        let first = model.edit(a)
        first.hidesRunningApps.wrappedValue = true
        let notes = URL(fileURLWithPath: "/System/Applications/Notes.app")
        let privacy = PreviewPrivacy(defaults: defaults)
        var finish: ((URL?) -> Void)?
        func pick() throws -> (URL?) -> Void {
            finish = nil
            model.addRunningExclusion(for: a) { finish = $0 }
            return try XCTUnwrap(finish)
        }
        let switched = try pick()
        model.select(b)
        model.edit(b).hidesRunningApps.wrappedValue = true
        switched(notes)
        XCTAssertTrue(model.profile.excludedRunningAppIDs.isEmpty)
        model.select(a)
        let reconnected = try pick()
        model.refresh([b])
        model.refresh(screens)
        XCTAssertEqual(model.selected, a)
        reconnected(notes)
        XCTAssertTrue(model.profile.excludedRunningAppIDs.isEmpty)
        first.hidesRunningApps.wrappedValue = false
        XCTAssertTrue(model.profile.hidesRunningApps)
        let current = model.edit(a)
        let protected = try pick()
        privacy.presentationProtected = true
        model.addRunningExclusion(for: a) { _ in XCTFail("保护中不能打开选择器") }
        current.hidesRunningApps.wrappedValue = false
        XCTAssertTrue(model.profile.hidesRunningApps)
        privacy.presentationProtected = false
        protected(notes)
        XCTAssertTrue(model.profile.excludedRunningAppIDs.isEmpty)
        let reset = try pick()
        current.wrappedValue = DisplayPreferences()
        current.hidesRunningApps.wrappedValue = true
        reset(notes)
        XCTAssertTrue(model.profile.excludedRunningAppIDs.isEmpty)
        try pick()(TrashMenuConstants.finderURL)
        XCTAssertNotNil(model.runningAppIssue)
        try pick()(URL(fileURLWithPath: "/Applications"))
        XCTAssertNotNil(model.runningAppIssue)
        try pick()(nil)
        XCTAssertNil(model.runningAppIssue)
        XCTAssertTrue(model.profile.excludedRunningAppIDs.isEmpty)
        try pick()(notes)
        try pick()(notes)
        XCTAssertNotNil(model.runningAppIssue)
        XCTAssertEqual(model.profile.excludedRunningAppIDs, [DockModel.appID(for: notes)])
        XCTAssertTrue(DisplayPreferences.load(for: b.id, defaults: defaults).excludedRunningAppIDs.isEmpty)
    }

    private func render(width: CGFloat, dark: Bool, scroll: Bool = false,
                        choose: @escaping RunningExclusionPicker.Choose) -> LaunchGroupUI {
        _ = NSApplication.shared
        let controller = DockController(realDock: RealDockWatcher(), defaults: defaults, present: { _ in })
        let page = DisplaySettingsPage(controller: controller, displays: { [screens] in screens }, chooseHiddenApp: choose)
        let view = NSHostingView(rootView: VStack(alignment: .leading, spacing: SettingsWindowLayout.sectionGap) {
            Text("显示器与外观").font(.title.bold())
            if scroll {
                ScrollView { page }.frame(height: 640)
            } else {
                page
            }
        }.frame(width: width).padding(24)
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, dark ? .dark : .light)
            .transaction { $0.disablesAnimations = true })
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        panel.contentView = view
        let ui = LaunchGroupUI(window: panel)
        ui.settle()
        return ui
    }

    func testKeyboardAddRemovePauseReopenAndResetOnOneScreen() throws {
        let notes = URL(fileURLWithPath: "/System/Applications/Notes.app")
        let id = DockModel.appID(for: notes)
        var reply: ((URL?) -> Void)?
        let ui = render(width: 431, dark: true, scroll: true) { reply = $0 }
        defer { ui.window.close() }
        func button(_ title: String) throws -> NSButton {
            try XCTUnwrap(ui.controls(NSButton.self).first { $0.title == title }, title)
        }
        XCTAssertFalse(try button("添加应用…").isEnabled)
        try ui.click("隐藏指定运行项")
        let add = try button("添加应用…")
        XCTAssertEqual(add.accessibilityLabel(), "添加要在本屏隐藏的运行应用")
        try pressSpace(add, in: ui)
        try XCTUnwrap(reply)(notes)
        ui.settle()
        XCTAssertEqual(DisplayPreferences.load(for: screens[0].id, defaults: defaults).hiddenRunningIDs, [id])
        try pressSpace(button("隐藏指定运行项"), in: ui)
        let closed = DisplayPreferences.load(for: screens[0].id, defaults: defaults)
        XCTAssertTrue(closed.hiddenRunningIDs.isEmpty)
        XCTAssertEqual(closed.excludedRunningAppIDs, [id])
        try ui.choose(screens[1].label(in: screens))
        XCTAssertEqual(try button("隐藏指定运行项").state, .off)
        try ui.choose(screens[0].label(in: screens))
        try ui.click("隐藏指定运行项")
        let remove = try button("移除")
        XCTAssertTrue(remove.accessibilityLabel()?.contains(id) == true)
        try pressSpace(remove, in: ui)
        XCTAssertTrue(DisplayPreferences.load(for: screens[0].id, defaults: defaults).excludedRunningAppIDs.isEmpty)
        try ui.click("添加应用…")
        try XCTUnwrap(reply)(notes)
        ui.settle()
        XCTAssertEqual(try button("恢复此屏默认设置").accessibilityLabel(), "恢复此屏默认设置")
        try ui.click("恢复此屏默认设置")
        XCTAssertNil(defaults.object(forKey: DisplayPreferenceConstants.keyPrefix + screens[0].id))
        XCTAssertNil(defaults.object(forKey: DisplayPreferenceConstants.keyPrefix + screens[1].id))
    }

    func testLongMissingIdentifiersDoNotCrowdOutRemoveInEitherAppearance() throws {
        let long = "com.example.creativetools.corporate.video.production.postprocessing.RenderStudio-Beta"
        let ids: Set<String> = [long, "com.apple.Notes", "com.apple.TextEdit"]
        DisplayPreferences(hidesRunningApps: true, excludedRunningAppIDs: ids).save(for: screens[0].id, defaults: defaults)
        for width: CGFloat in [431, 620] {
            for dark in [false, true] {
                let ui = render(width: width, dark: dark) { _ in XCTFail("不应弹出选择器") }
                defer { ui.window.close() }
                let root = try XCTUnwrap(ui.window.contentView)
                XCTAssertEqual(root.bounds.width, width + 48)
                let rows = ui.controls(NSButton.self).filter { $0.title == "移除" }
                XCTAssertEqual(rows.count, ids.count)
                XCTAssertTrue(rows.contains { $0.accessibilityLabel()?.contains(long) == true })
                XCTAssertTrue(rows.allSatisfy { $0.frame.width >= $0.intrinsicContentSize.width - 1 && $0.isEnabled })
                try ui.capture("c3-exclusions-\(Int(width))-\(dark ? "dark" : "light")")
            }
        }
    }
}
