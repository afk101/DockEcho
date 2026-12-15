import SwiftUI
import XCTest
@testable import DockEcho

@MainActor
final class OverlapSettingsTests: XCTestCase {
    func testPerDisplaySwitchSurvivesEditingAnotherField() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = DisplayPreferenceConstants.keyPrefix + "A"
        let data = try PropertyListSerialization.data(fromPropertyList: [
            "isEnabled": true, "hideOnOverlap": true, "autohide": true
        ], format: .binary, options: 0)
        defaults.set(data, forKey: key)
        var profile = DisplayPreferences.load(for: "A", defaults: defaults)
        profile.orientation = .left
        profile.save(for: "A", defaults: defaults)
        let saved = try XCTUnwrap(defaults.data(forKey: key))
        let value = try PropertyListSerialization.propertyList(from: saved, format: nil) as? [String: Any]
        XCTAssertEqual(value?["hideOnOverlap"] as? Bool, true)
        XCTAssertEqual(value?["autohide"] as? Bool, true)
        XCTAssertFalse(DisplayPreferences.load(for: "B", defaults: defaults).hideOnOverlap)
        DisplayPreferences().save(for: "A", defaults: defaults)
        XCTAssertNil(defaults.object(forKey: key))
    }

    func testEarlierOrInvalidFlagDoesNotChangeExistingPreferences() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var values: [String: Any] = ["isEnabled": false, "orientation": "right", "tileSize": 32,
                                     "runningItems": "local", "autohide": false]
        for malformed in [false, true] {
            if malformed { values["hideOnOverlap"] = "yes" }
            let data = try PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0)
            defaults.set(data, forKey: DisplayPreferenceConstants.keyPrefix + "A")
            let profile = DisplayPreferences.load(for: "A", defaults: defaults)
            XCTAssertFalse(profile.hideOnOverlap)
            XCTAssertEqual(profile, DisplayPreferences(isEnabled: false, orientation: .right, autohide: false,
                                                       tileSize: 32, runningItems: .local))
        }
    }
}

extension OverlapSettingsTests {
    private func page(_ f: OverlapFixture, compact: Bool) throws -> LaunchGroupUI {
        let displays = zip(f.screens, ["工作显示器", "剪辑显示器", "参考显示器"]).map {
            DisplayChoice(id: ScreenGeometry.displayKey($0), name: $1, frame: $0.frame)
        }
        let width: CGFloat = compact ? 431 : 511
        let view = NSHostingView(rootView: VStack(alignment: .leading, spacing: SettingsWindowLayout.sectionGap) {
            Text("显示器与外观").font(.title.bold())
            DisplaySettingsPage(controller: f.host, displays: { displays })
                .environment(\.settingsSearchPage, .displays)
        }
        .frame(width: width).padding(24)
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(\.colorScheme, compact ? .dark : .light))
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.appearance = NSAppearance(named: compact ? .darkAqua : .aqua)
        panel.contentView = view
        let ui = LaunchGroupUI(window: panel)
        ui.settle()
        try ui.choose("2 · 左侧")
        XCTAssertEqual(view.bounds.width, width + 48)
        return ui
    }

    private func overlap(_ ui: LaunchGroupUI) throws -> NSSwitch {
        XCTAssertEqual(ui.controls(NSSwitch.self).count, 6)
        let item = try XCTUnwrap(SettingsSearchIndex.item("overlap"))
        let content = try XCTUnwrap(ui.window.contentView)
        return try XCTUnwrap(SettingsSearchLocation(item, in: content)?.control as? NSSwitch)
    }

    private func automatic(_ ui: LaunchGroupUI) throws -> NSSegmentedControl {
        try XCTUnwrap(ui.controls(NSSegmentedControl.self).first { $0.label(forSegment: 1) == "开启" })
    }

    func testNativeSwitchControlsOnlyTheSelectedCopyAndSurvivesRelaunch() async throws {
        let env = ProcessInfo.processInfo.environment
        let phase = env["DOCKECHO_OVERLAP_PHASE"]
        let id = env["DOCKECHO_OVERLAP_SUITE"].flatMap(UUID.init(uuidString:)) ?? UUID()
        let f = try OverlapFixture(suite: "DockEcho.Overlap." + id.uuidString, reopening: phase == "read")
        defer { f.close(clear: phase != "write") }
        let key = ScreenGeometry.displayKey(f.left)
        let left = try XCTUnwrap(f.copies[ScreenGeometry.displayID(f.left)])
        let main = try XCTUnwrap(f.copies[ScreenGeometry.displayID(f.main)])
        if phase == "read" {
            try await f.finish()
        } else {
            let ui = try page(f, compact: false)
            defer { ui.window.close() }
            let normal = try automatic(ui)
            normal.selectedSegment = 1
            XCTAssertTrue(normal.sendAction(normal.action, to: normal.target))
            ui.settle()
            XCTAssertTrue(left.ignoresMouseEvents)
            let toggle = try overlap(ui)
            XCTAssertEqual(toggle.state, .off)
            XCTAssertTrue(toggle.isEnabled)
            f.sample([f.left], covering: f.left)
            toggle.state = .on
            XCTAssertTrue(toggle.sendAction(toggle.action, to: toggle.target))
            try await f.finish()
            XCTAssertTrue(f.defaults.synchronize())
        }
        let saved = DisplayPreferences.load(for: key, defaults: try XCTUnwrap(UserDefaults(suiteName: f.suite)))
        XCTAssertEqual(saved, DisplayPreferences(autohide: true, hideOnOverlap: true))
        XCTAssertFalse(left.ignoresMouseEvents)
        XCTAssertNotNil(left.overlapShelf)
        XCTAssertNotNil(main.reservation)
        try await f.confirm()
        XCTAssertTrue(left.ignoresMouseEvents)
        XCTAssertFalse(main.ignoresMouseEvents)
        print("Overlap: \(phase ?? "combined"), PID \(ProcessInfo.processInfo.processIdentifier), physical \(NSScreen.screens.map(\.frame)), sampled screens \(f.screens.count)")
        for compact in [false, true] {
            let ui = try page(f, compact: compact)
            defer { ui.window.close() }
            XCTAssertEqual(try overlap(ui).state, .on)
            XCTAssertEqual(try automatic(ui).selectedSegment, 1)
            XCTAssertFalse(try automatic(ui).isEnabled)
            try ui.capture("overlap")
            if env["DOCKECHO_OVERLAP_RENDER"] == "1" {
                let view = try XCTUnwrap(ui.window.contentView)
                let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: bitmap)
                try Self.save(bitmap, compact ? "settings-dark" : "settings-light")
            }
            guard compact, phase != "write" else { continue }
            f.prohibit()
            try overlap(ui).performClick(nil)
            ui.settle()
            XCTAssertNil(left.overlapShelf)
            XCTAssertTrue(left.ignoresMouseEvents)
            XCTAssertTrue(try automatic(ui).isEnabled)
            XCTAssertNil(f.host.countRefresh)
            // Restore through the re-enabled native picker, not a write into the preference domain.
            let normal = try automatic(ui)
            normal.selectedSegment = 0
            XCTAssertTrue(normal.sendAction(normal.action, to: normal.target))
            ui.settle()
            XCTAssertFalse(left.ignoresMouseEvents)
            XCTAssertNil(f.defaults.object(forKey: DisplayPreferenceConstants.keyPrefix + key))
        }
    }

    static func save(_ bitmap: NSBitmapImageRep, _ name: String) throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(".build/overlap-7659385285/evidence")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let bytes = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try bytes.write(to: folder.appendingPathComponent(name + ".png"))
        print("AppKit: \(name) \(bitmap.pixelsWide) × \(bitmap.pixelsHigh)")
    }
}
