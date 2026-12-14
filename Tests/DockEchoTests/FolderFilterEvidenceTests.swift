import AppKit
import XCTest
@testable import DockEcho

extension FolderPreviewTests {
    @MainActor private func captureFilter(_ view: NSView, _ name: String) throws {
        XCTAssertFalse(try XCTUnwrap(view.window).isVisible)
        guard ProcessInfo.processInfo.environment["DOCKECHO_FILTER_EVIDENCE"] == "1" else { return }
        let base = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(".build/B1/evidence")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        view.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        let image = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            view.cacheDisplay(in: view.bounds, to: image)
            view.cacheDisplay(in: view.bounds, to: image)
        }
        try XCTUnwrap(image.representation(using: .png, properties: [:])).write(to: base.appendingPathComponent(name + ".png"))
    }

    @MainActor func testFilterSettingsAnchorsAndRelaunch() throws {
        _ = NSApplication.shared
        let env = ProcessInfo.processInfo.environment
        let phase = env["DOCKECHO_FILTER_PHASE"]
        let id = env["DOCKECHO_FILTER_SUITE"].flatMap(UUID.init(uuidString:)) ?? UUID()
        let suite = "DockEcho.Filter." + id.uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { if phase != "write" { defaults.removePersistentDomain(forName: suite) } }
        let settings = DockEchoSettings.isolated(defaults)
        let existing = Set(NSApp.windows)
        let owner = DockEchoSettingsWindow(settings: settings)
        defer { withExtendedLifetime(owner) {} }
        let window = try XCTUnwrap(NSApp.windows.first { !existing.contains($0) && $0.title == SettingsWindowText.title })
        defer { window.close() }
        let ui = LaunchGroupUI(window: window), view = try XCTUnwrap(window.contentView)
        ui.settle()
        let sidebar = try XCTUnwrap(ui.controls(NSTableView.self).first)
        sidebar.selectRowIndexes([try XCTUnwrap(SettingsCategory.allCases.firstIndex(of: .files))], byExtendingSelection: false)
        ui.settle()
        let toggle = FolderFilterSettings.toggle, scope = FolderFilterSettings.scope
        func location(_ item: SettingsSearchItem) throws -> SettingsSearchLocation {
            try XCTUnwrap(SettingsSearchLocation(item, in: view), item.id)
        }
        if phase != "read" {
            XCTAssertFalse(try location(toggle).enabled)
            let master = try location(XCTUnwrap(SettingsSearchIndex.item("folders")))
            try XCTUnwrap(master.control as? NSSwitch).performClick(nil)
            ui.settle()
            XCTAssertFalse(try location(scope).enabled)
            try XCTUnwrap(location(toggle).control as? NSSwitch).performClick(nil)
            ui.settle()
            let picker = try XCTUnwrap(location(scope).control as? NSPopUpButton)
            XCTAssertEqual(picker.titleOfSelectedItem, FolderFilterScope.fullName.title)
            try XCTUnwrap(picker.menu).performActionForItem(at: 1)
            ui.settle()
            XCTAssertTrue(defaults.synchronize())
        }
        XCTAssertTrue(settings.folders.enabled && settings.folders.filterCurrentLevel)
        XCTAssertFalse(settings.folders.previewFiles || settings.folders.showHidden || settings.folders.browseSubfolders)
        XCTAssertEqual(settings.folders.filterScope, .stem)
        XCTAssertEqual(try (location(toggle).control as? NSSwitch)?.state, .on)
        XCTAssertEqual(try (location(scope).control as? NSPopUpButton)?.titleOfSelectedItem, FolderFilterScope.stem.title)
        if phase == "write" { return }
        for dark in [false, true] {
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.setContentSize(dark ? SettingsWindowLayout.minimumSize : SettingsWindowLayout.size)
            ui.settle()
            let row = try location(scope).row
            row.scrollToVisible(row.bounds.insetBy(dx: 0, dy: -SettingsWindowLayout.margin))
            ui.settle()
            for item in [toggle, scope] {
                let anchor = try location(item).row
                XCTAssertTrue(anchor.visibleRect.contains(anchor.bounds.insetBy(dx: 8, dy: 1)))
            }
            try captureFilter(view, dark ? "settings-dark" : "settings-light")
        }
    }

    @MainActor func testFilterLongRowsAndNoMatchInBothAppearances() throws {
        let folder = try newSubfolder("中国画展 · 2026 春季特刊（设计与印厂联合确认稿）", in: makePreviewFolder())
        for name in ["01 主视觉.ai", "02 送印校样 v2.pdf", "03 送印校样 v10.pdf", "04 送印校样 v12（印厂二次打样）.pdf",
                     "05 送印校样 v13（修改说明）.docx", "06 送印校样 🏞️ 封面 v14.pdf", "07 展览现场.jpg"] {
            try Data(name.utf8).write(to: folder.appendingPathComponent(name))
        }
        for compact in [false, true] {
            let label = compact ? "dark" : "light"
            let (controller, panel, _, _) = try openFolderBrowser(folder, compact: compact, filter: .fullName)
            defer { controller.hideNow() }
            panel.appearance = NSAppearance(named: compact ? .darkAqua : .aqua)
            let view = panel.content, frame = panel.frame
            try focusFolderList(panel)
            try editFilter(panel, "送印 pdf")
            try leaveFilter(panel)
            XCTAssertEqual(view.table.items.count, 4)
            XCTAssertEqual(frame, panel.frame)
            try captureFilter(view, "filter-" + label)
            try editFilter(panel, "送印 v20")
            XCTAssertTrue(view.table.items.isEmpty)
            XCTAssertEqual(frame, panel.frame)
            try captureFilter(view, "empty-" + label)
        }
    }
}
