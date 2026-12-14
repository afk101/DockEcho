import SwiftUI
import XCTest
@testable import DockEcho

@MainActor
final class FitExceptionSettingsTests: XCTestCase {
    private let fixture = ToolApplications()
    private let suite = "DockEcho.FitExceptionSettings." + UUID().uuidString
    private lazy var defaults = UserDefaults(suiteName: suite)!
    private lazy var privacy = PreviewPrivacy(defaults: defaults)
    private let id = "org.example.Editor"

    override func tearDown() {
        MainActor.assumeIsolated {
            fixture.clean()
            defaults.removePersistentDomain(forName: suite)
        }
    }

    private func render(choose: @escaping () -> URL?,
                        name: @escaping (String) -> String? = { _ in "编辑器" }) -> LaunchGroupUI {
        _ = NSApplication.shared
        let view = NSHostingView(rootView: SettingsGroup {
            FitExceptionSettings(defaults: defaults, privacy: privacy, chooseApp: choose, appName: name)
        }.defaultAppStorage(defaults).frame(width: 320).transaction { $0.disablesAnimations = true })
        let window = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 320, height: 480),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        let ui = LaunchGroupUI(window: window)
        ui.settle()
        return ui
    }

    func testPickerValidatesDeduplicatesAndKeepsPreviewListIndependent() throws {
        let app = try fixture.make("编辑器", identifier: id)
        privacy.excludeApp("org.example.B", true)
        var choice: URL?
        let ui = render(choose: { choice })
        defer { ui.window.close() }
        try ui.click("添加应用…")
        choice = app.appendingPathComponent("Contents")
        try ui.click("添加应用…")
        XCTAssertNil(defaults.object(forKey: FitExceptions.key))
        choice = app
        try ui.click("添加应用…")
        try ui.click("添加应用…")
        XCTAssertEqual(defaults.stringArray(forKey: FitExceptions.key), [id])
        let remove = try XCTUnwrap(ui.controls(NSButton.self).first { $0.title == "移除" })
        XCTAssertEqual(remove.accessibilityLabel(), "从留边例外中移除 编辑器，\(id)")
        try ui.click("移除")
        XCTAssertEqual(defaults.stringArray(forKey: FitExceptions.key), [])
        XCTAssertEqual(privacy.rules.excludedApps, ["org.example.B"])
    }

    func testNoReplyAcrossProtectionChangedListOrDisabledMaster() throws {
        let app = try fixture.make("编辑器", identifier: id)
        var interrupt: () -> Void = {
            self.privacy.presentationProtected = true
            self.privacy.presentationProtected = false
        }
        let ui = render(choose: { interrupt(); return app })
        defer { ui.window.close() }
        try ui.click("添加应用…")
        XCTAssertNil(defaults.object(forKey: FitExceptions.key))
        interrupt = { self.defaults.set(["org.example.B"], forKey: FitExceptions.key) }
        try ui.click("添加应用…")
        XCTAssertEqual(defaults.stringArray(forKey: FitExceptions.key), ["org.example.B"])
        interrupt = { self.defaults.set(false, forKey: GeneralPreference.keepWindowsClearOfDock.key) }
        try ui.click("添加应用…")
        XCTAssertEqual(defaults.stringArray(forKey: FitExceptions.key), ["org.example.B"])
        XCTAssertEqual(ui.controls(NSButton.self).first { $0.title == "添加应用…" }?.isEnabled, false)
    }

    func testNamesAreOnlyResolvedOnDemandAndControlsFitAtNarrowWidth() throws {
        let ids = [id, "org.example.PostProduction.AudioEditing.Studio.ProfessionalEdition", "org.example.Missing"]
        defaults.set(ids, forKey: FitExceptions.key)
        var lookups = [String]()
        let ui = render(choose: { nil }, name: { id in
            lookups.append(id)
            return id == ids.last ? nil : "电影后期制作与多语言字幕编辑工作室 Professional Edition"
        })
        defer { ui.window.close() }
        XCTAssertTrue(lookups.isEmpty)
        try ui.click("查看 3 项")
        XCTAssertEqual(ui.controls(NSButton.self).filter { $0.title == "移除" }.count, 3)
        XCTAssertEqual(Set(lookups), Set(ids))
        try ui.capture("fit-exceptions-compact")
        privacy.presentationProtected = true
        ui.settle()
        XCTAssertTrue(ui.controls(NSButton.self).isEmpty)
        lookups.removeAll()
        privacy.presentationProtected = false
        ui.settle()
        XCTAssertTrue(lookups.isEmpty)
        XCTAssertFalse(ui.controls(NSButton.self).contains { $0.title == "移除" })
        XCTAssertEqual(defaults.stringArray(forKey: FitExceptions.key), ids)
    }

    func testRealGeneralPageRespectsMasterAndProtection() throws {
        _ = NSApplication.shared
        defaults.set([id], forKey: FitExceptions.key)
        let settings = DockEchoSettings.isolated(defaults, privacy: privacy)
        let before = NSApp.windows
        let owner = DockEchoSettingsWindow(settings: settings)
        defer { withExtendedLifetime(owner) {} }
        let window = try XCTUnwrap(NSApp.windows.first { !before.contains($0) && $0.title == SettingsWindowText.title })
        defer { window.close() }
        window.appearance = NSAppearance(named: .darkAqua)
        window.setContentSize(window.minSize)
        let ui = LaunchGroupUI(window: window)
        ui.settle()
        try ui.click("查看 1 项")
        try ui.capture("fit-general-compact")
        window.recalculateKeyViewLoop()
        var loop = Set<ObjectIdentifier>()
        var next: NSView? = ui.controls(NSTableView.self).first
        while let view = next, loop.insert(ObjectIdentifier(view)).inserted { next = view.nextKeyView }
        for title in ["添加应用…", "收起", "移除"] {
            let button = try XCTUnwrap(ui.controls(NSButton.self).first { $0.title == title })
            XCTAssertTrue(loop.contains(ObjectIdentifier(button)), title)
            XCTAssertTrue(window.makeFirstResponder(button))
            XCTAssertTrue(window.firstResponder === button)
        }
        window.makeFirstResponder(nil)
        let toggle = try XCTUnwrap(ui.controls(NSSwitch.self).dropFirst(2).first)
        toggle.performClick(nil)
        ui.settle()
        XCTAssertFalse(GeneralPreference.keepWindowsClearOfDock.value(in: defaults))
        XCTAssertFalse(ui.controls(NSButton.self).contains { $0.title == "移除" })
        toggle.performClick(nil)
        ui.settle()
        try ui.click("查看 1 项")
        let remove = try XCTUnwrap(ui.controls(NSButton.self).first { $0.title == "移除" })
        privacy.presentationProtected = true
        ui.settle()
        XCTAssertNil(remove.window)
        let sidebar = try XCTUnwrap(ui.controls(NSTableView.self).first)
        sidebar.selectRowIndexes([0], byExtendingSelection: false)
        ui.settle()
        XCTAssertFalse(ui.controls(NSButton.self).contains { $0.title == "添加应用…" || $0.title == "查看 1 项" })
        privacy.presentationProtected = false
        ui.settle()
        XCTAssertFalse(ui.controls(NSButton.self).contains { $0.title == "移除" })
        XCTAssertEqual(defaults.stringArray(forKey: FitExceptions.key), [id])
    }
}
