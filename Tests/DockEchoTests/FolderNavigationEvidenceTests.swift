import AppKit
import Carbon.HIToolbox
import XCTest
@testable import DockEcho

extension FolderPreviewTests {
    @MainActor private func captureFolder(_ view: NSView, name: String) throws {
        XCTAssertFalse(try XCTUnwrap(view.window).isVisible)
        guard ProcessInfo.processInfo.environment["DOCKECHO_CAPTURE_NAVIGATION"] == "1" else { return }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(".build/folder-navigation-7658214346/evidence")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        view.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            view.cacheDisplay(in: view.bounds, to: rep)
            view.cacheDisplay(in: view.bounds, to: rep)
        }
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: root.appendingPathComponent(name + ".png"))
        print("本机离屏实绘 \(name) \(rep.pixelsWide)×\(rep.pixelsHigh)")
    }

    @MainActor func testNavigationSettingsFromFilesPageAndRelaunch() throws {
        _ = NSApplication.shared
        let env = ProcessInfo.processInfo.environment
        let phase = env["DOCKECHO_NAVIGATION_PHASE"]
        let id = env["DOCKECHO_NAVIGATION_SUITE"].flatMap(UUID.init(uuidString:)) ?? UUID()
        let suite = "DockEcho.Navigation." + id.uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { if phase != "write" { defaults.removePersistentDomain(forName: suite) } }
        let existing = NSApp.windows
        let settings = DockEchoSettings.isolated(defaults)
        let owner = DockEchoSettingsWindow(settings: settings)
        defer { withExtendedLifetime(owner) {} }
        let window = try XCTUnwrap(NSApp.windows.first { !existing.contains($0) && $0.title == SettingsWindowText.title })
        defer { window.close() }
        let ui = LaunchGroupUI(window: window)
        ui.settle()
        let sidebar = try XCTUnwrap(ui.controls(NSTableView.self).first)
        let page = try XCTUnwrap(SettingsCategory.allCases.firstIndex(of: .files))
        sidebar.selectRowIndexes([page], byExtendingSelection: false)
        ui.settle()
        let content = try XCTUnwrap(window.contentView)
        let item = try XCTUnwrap(SettingsSearchIndex.item("folders"))
        let master = try XCTUnwrap(SettingsSearchLocation(item, in: content)?.control as? NSSwitch)
        func navigationSwitch() throws -> NSSwitch {
            let target = try XCTUnwrap(SettingsSearchIndex.item("subfolders"))
            // Search only returns enabled controls. Check this row's actual switch even before enabling previews.
            let row = try XCTUnwrap(SettingsSearchLocation(target, in: content)?.row)
            return try XCTUnwrap(ui.controls(NSSwitch.self).first { row.bounds.contains($0.convert($0.bounds, to: row)) })
        }
        let navigation = try navigationSwitch()
        if phase != "read" {
            XCTAssertFalse(settings.folders.browseSubfolders || navigation.isEnabled)
            master.performClick(nil)
            ui.settle()
            XCTAssertTrue(settings.folders.enabled && navigation.isEnabled)
            navigation.performClick(nil)
            ui.settle()
            XCTAssertFalse(settings.folders.previewFiles || settings.folders.showHidden)
            XCTAssertTrue(defaults.synchronize())
        }
        XCTAssertTrue(settings.folders.enabled && settings.folders.browseSubfolders)
        XCTAssertEqual(navigation.state, .on)
        XCTAssertFalse(settings.folders.previewFiles || settings.folders.showHidden)
        XCTAssertFalse(defaults.fileTrayEnabled || defaults.trayCopyEnabled)
        if phase == "write" { return }
        for compact in [false, true] {
            window.appearance = NSAppearance(named: compact ? .darkAqua : .aqua)
            window.setContentSize(compact ? SettingsWindowLayout.minimumSize : SettingsWindowLayout.size)
            ui.settle()
            let button = try navigationSwitch()
            button.scrollToVisible(button.bounds.insetBy(dx: 0, dy: -SettingsWindowLayout.margin))
            ui.settle()
            let view = try XCTUnwrap(window.contentView)
            XCTAssertTrue(view.bounds.contains(button.convert(button.bounds, to: view)))
            try captureFolder(view, name: compact ? "settings-dark" : "settings-light")
        }
        try navigationSwitch().performClick(nil)
        ui.settle()
        XCTAssertFalse(FolderPreviewPreferences(defaults: defaults).browseSubfolders)
        XCTAssertTrue(settings.folders.enabled)
    }

    @MainActor func testNavigationTwoAppearancesKeepPointerTargetAndVisibleSelection() throws {
        let root = try newSubfolder("春季特刊", in: makePreviewFolder())
        let parent = try newSubfolder("03 设计交付", in: root)
        let child = try newSubfolder("06 印前校对（设计与印厂联合确认稿）", in: parent)
        for name in ["01 版面规划", "02 采访录音", "04 插图", "05 发行计划"] {
            _ = try newSubfolder(name, in: root)
        }
        for name in ["01 封面", "02 目录", "03 专访", "04 摄影", "05 索引", "07 归档"] {
            _ = try newSubfolder(name, in: parent)
        }
        for name in ["01 封面.png", "02 跨页.png"] {
            try sampleImage(child.appendingPathComponent(name), red: name.hasPrefix("01"))
        }
        try samplePDF(child.appendingPathComponent("03 专访与插图.pdf"))
        for name in ["04 字体清单.txt", "05 印刷数量.csv", "06 校对说明（仅供印前复核）.txt"] {
            try Data(name.utf8).write(to: child.appendingPathComponent(name))
        }
        _ = try newSubfolder("07 备用方案", in: child)
        for compact in [false, true] {
            let label = compact ? "dark" : "light"
            let (controller, panel, _, target) = try openFolderBrowser(root, compact: compact)
            defer { controller.hideNow() }
            panel.appearance = NSAppearance(named: compact ? .darkAqua : .aqua)
            let view = panel.content, table = view.table
            try focusFolderList(panel)
            for _ in 0..<2 { try sendFileKey(panel, kVK_DownArrow) }
            XCTAssertEqual(table.items[table.selectedRow], parent)
            try sendFileKey(panel, kVK_RightArrow)
            untilFileState("parent") { table.level?.location.url == parent }
            for _ in 0..<5 { try sendFileKey(panel, kVK_DownArrow) }
            XCTAssertEqual(table.items[table.selectedRow], child)
            let frame = panel.frame
            try sendFileKey(panel, kVK_RightArrow)
            untilFileState("print proofs") { table.level?.location.url == child }
            XCTAssertEqual(table.items.count, 7)
            XCTAssertTrue(target.screen.visibleFrame.contains(panel.frame))
            try captureFolder(view, name: "child-" + label)
            try sendFileKey(panel, kVK_LeftArrow)
            untilFileState("design selection restored") { table.level?.location.url == parent }
            XCTAssertEqual(table.selectedRow, 5)
            XCTAssertEqual(frame, panel.frame)
            try captureFolder(view, name: "restored-" + label)
            try sendFileKey(panel, kVK_LeftArrow)
            untilFileState("project selection restored") { table.level?.location.url == root }
            XCTAssertEqual(table.selectedRow, 2)
            XCTAssertEqual(frame, panel.frame)
            XCTAssertFalse(panel.isVisible || panel.isKeyWindow)
        }
    }
}
