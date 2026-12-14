import SwiftUI
import XCTest
@testable import DockEcho

extension LaunchGroupUI {
    func waitForCopy(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(3)
        while !condition() && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(condition(), file: file, line: line)
        settle()
    }

    func captureCopy(_ name: String) throws {
        settle()
        let root = try XCTUnwrap(window.contentView)
        for button in controls(NSButton.self) where !button.isHiddenOrHasHiddenAncestor {
            let frame = button.convert(button.bounds, to: root)
            XCTAssertGreaterThanOrEqual(frame.minX, 0, button.title)
            XCTAssertLessThanOrEqual(frame.maxX, root.bounds.maxX, button.title)
        }
        guard ProcessInfo.processInfo.environment["DOCKECHO_CAPTURE_TRAY_COPY"] == "1" else { return }
        let dest = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(".build/tray-copy-7657895576")
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        // A titled NSPanel draws its system background and frame above the transparent content.
        let view = window is FileTray ? try XCTUnwrap(root.superview) : root
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            view.cacheDisplay(in: view.bounds, to: bitmap)
            view.cacheDisplay(in: view.bounds, to: bitmap)
        }
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            .write(to: dest.appendingPathComponent(name + ".png"))
    }
}

@MainActor final class TrayCopySettingsTests: XCTestCase {
    private func editor(_ defaults: UserDefaults, compact: Bool, choose: @escaping () -> [URL]) -> LaunchGroupUI {
        _ = NSApplication.shared
        let host = NSHostingView(rootView: TrayCopySettings(defaults: defaults, choose: choose)
            .defaultAppStorage(defaults)
            .frame(width: compact ? SettingsWindowLayout.minimumGroupWidth : 512)
            .padding(SettingsWindowLayout.rowInset).background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, compact ? .dark : .light))
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.appearance = NSAppearance(named: compact ? .darkAqua : .aqua)
        panel.contentView = host
        let ui = LaunchGroupUI(window: panel)
        ui.settle()
        return ui
    }

    func testIndependentSwitchAddRemoveAndReadBackFoldersOnly() throws {
        let f = try TrayCopyFixture()
        let a = try f.folder("春季项目/设计组/交付")
        let b = try f.folder("春季项目/文案组/交付")
        var selection = [a, b, a]
        let ui = editor(f.defaults, compact: false) { selection }
        defer { ui.window.close() }
        XCTAssertFalse(f.defaults.trayCopyEnabled)
        XCTAssertEqual(f.defaults.trayCopyFolders, [])
        let toggle = try XCTUnwrap(ui.controls(NSSwitch.self).first)
        toggle.performClick(nil)
        ui.settle()
        XCTAssertTrue(f.defaults.trayCopyEnabled)
        XCTAssertFalse(f.defaults.fileTrayEnabled)
        XCTAssertTrue(f.defaults.openFilesOnDrop)
        try ui.click("添加目录…")
        ui.waitForCopy { f.defaults.trayCopyFolders?.count == 2 }
        XCTAssertEqual(f.defaults.trayCopyFolders?.map(\.url.path), [a.path, b.path])
        let initial = try XCTUnwrap(f.defaults.data(forKey: TrayCopyDefaults.foldersKey))
        for invalid in [[], [a], [try f.folder("三"), try f.file()]] {
            selection = invalid
            try ui.click("添加目录…")
            ui.waitForCopy { ui.controls(NSButton.self).contains { $0.title == "添加目录…" && $0.isEnabled } }
            XCTAssertEqual(f.defaults.data(forKey: TrayCopyDefaults.foldersKey), initial)
        }
        toggle.performClick(nil)
        ui.settle()
        XCTAssertFalse(f.defaults.trayCopyEnabled)
        XCTAssertEqual(f.defaults.data(forKey: TrayCopyDefaults.foldersKey), initial)
        toggle.performClick(nil)
        let saved = try XCTUnwrap(UserDefaults(suiteName: f.suite))
        XCTAssertEqual(Set(saved.persistentDomain(forName: f.suite)?.keys.map { $0 } ?? []),
                       Set([TrayCopyDefaults.enabledKey, TrayCopyDefaults.foldersKey]))
        for compact in [false, true] {
            let reopened = editor(saved, compact: compact) { XCTFail("no picker on reopen"); return [] }
            defer { reopened.window.close() }
            XCTAssertEqual(reopened.controls(NSSwitch.self).first?.state, .on)
            let remove = reopened.controls(NSButton.self).filter { $0.title == "移除" }
            XCTAssertEqual(remove.count, 2)
            XCTAssertNotEqual(remove.first?.accessibilityLabel(), remove.last?.accessibilityLabel())
            try reopened.captureCopy(compact ? "settings-dark" : "settings-light")
            if compact {
                try reopened.click("移除")
                XCTAssertEqual(saved.trayCopyFolders?.count, 1)
                XCTAssertTrue(FileManager.default.fileExists(atPath: a.path))
                XCTAssertTrue(FileManager.default.fileExists(atPath: b.path))
            }
        }
    }

    func testPickerCrossingProtectionAndDamagedCatalogNeverWrite() throws {
        let f = try TrayCopyFixture()
        let selected = try f.folder("私密-84")
        f.defaults.set(true, forKey: TrayCopyDefaults.enabledKey)
        let ui = editor(f.defaults, compact: true) {
            f.defaults.set(true, forKey: PreviewPrivacyKeys.presentation)
            f.defaults.set(false, forKey: PreviewPrivacyKeys.presentation)
            return [selected]
        }
        defer { ui.window.close() }
        try ui.click("添加目录…")
        XCTAssertNil(f.defaults.object(forKey: TrayCopyDefaults.foldersKey))
        let invalid = Data([1, 2, 3])
        f.defaults.set(invalid, forKey: TrayCopyDefaults.foldersKey)
        let broken = editor(f.defaults, compact: false) { XCTFail(); return [] }
        defer { broken.window.close() }
        XCTAssertNil(f.defaults.trayCopyFolders)
        XCTAssertFalse(broken.controls(NSButton.self).contains { $0.title == "添加目录…" })
        XCTAssertEqual(f.defaults.data(forKey: TrayCopyDefaults.foldersKey), invalid)
    }

    func testActualSettingsPageDetachesFoldersDuringPresentation() throws {
        _ = NSApplication.shared
        let f = try TrayCopyFixture()
        f.defaults.set(true, forKey: TrayCopyDefaults.enabledKey)
        f.defaults.set(true, forKey: FileTrayConstants.enabledKey)
        let record = try PropertyListEncoder().encode([TrayCopyFolder(f.folder("春季项目/设计组/交付")),
                                                      TrayCopyFolder(f.folder("春季项目/文案组/交付"))])
        f.defaults.set(record, forKey: TrayCopyDefaults.foldersKey)
        let existing = NSApp.windows
        let settings = DockEchoSettings.isolated(f.defaults)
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
        let button = try XCTUnwrap(ui.controls(NSButton.self).first { $0.title == "移除" })
        for compact in [false, true] {
            window.appearance = NSAppearance(named: compact ? .darkAqua : .aqua)
            window.setContentSize(compact ? SettingsWindowLayout.minimumSize : SettingsWindowLayout.size)
            ui.settle()
            let buttons = ui.controls(NSButton.self).filter { $0.title == "移除" }
            let last = try XCTUnwrap(buttons.last)
            last.scrollToVisible(last.bounds.insetBy(dx: 0, dy: -SettingsWindowLayout.margin))
            ui.settle()
            try ui.captureCopy(compact ? "page-compact" : "page-light")
        }
        settings.privacy.presentationProtected = true
        XCTAssertNil(button.window)
        sidebar.selectRowIndexes([page], byExtendingSelection: false)
        ui.settle()
        XCTAssertTrue(ui.controls(NSSwitch.self).isEmpty)
        settings.privacy.presentationProtected = false
        ui.settle()
        XCTAssertNotEqual(sidebar.selectedRow, page)
        XCTAssertEqual(f.defaults.data(forKey: TrayCopyDefaults.foldersKey), record)
    }

    func testRelaunchWithSavedLocalIdentity() throws {
        let env = ProcessInfo.processInfo.environment
        let phase = env["DOCKECHO_COPY_PHASE"]
        let id = env["DOCKECHO_COPY_SUITE"].flatMap(UUID.init(uuidString:)) ?? UUID()
        let key = "DockEcho.Copy.Cold." + id.uuidString
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(".build").appendingPathComponent(key, isDirectory: true)
        if phase != "read" {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
            let defaults = try XCTUnwrap(UserDefaults(suiteName: key))
            let ui = editor(defaults, compact: false) { [root] }
            defer { ui.window.close() }
            try XCTUnwrap(ui.controls(NSSwitch.self).first).performClick(nil)
            ui.settle()
            try ui.click("添加目录…")
            ui.waitForCopy { defaults.trayCopyFolders?.count == 1 }
            XCTAssertTrue(defaults.synchronize())
        }
        if phase == "write" { return }
        let reopened = try XCTUnwrap(UserDefaults(suiteName: key))
        defer {
            reopened.removePersistentDomain(forName: key)
            try? FileManager.default.removeItem(at: root)
        }
        XCTAssertTrue(reopened.trayCopyEnabled)
        XCTAssertEqual(reopened.trayCopyFolders, [try TrayCopyFolder(root)])
        let ui = editor(reopened, compact: true) { XCTFail(); return [] }
        defer { ui.window.close() }
        XCTAssertEqual(ui.controls(NSSwitch.self).first?.state, .on)
        XCTAssertTrue(ui.controls(NSButton.self).contains { $0.title == "移除" })
    }
}
