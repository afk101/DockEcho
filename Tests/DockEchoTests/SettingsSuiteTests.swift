import AppKit
import XCTest
@testable import DockEcho

/// Drive the same sidebar, controls and action targets twice, once from clean
/// defaults and once after rebuilding the window and every preference model.
@MainActor
final class SettingsSuiteTests: XCTestCase {
    func testEveryPageAndReopen() throws {
        _ = NSApplication.shared
        let suite = "DockEcho.Unified." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try visit(defaults, reopening: false)
        try visit(try XCTUnwrap(UserDefaults(suiteName: suite)), reopening: true)
    }

    private func visit(_ defaults: UserDefaults, reopening: Bool) throws {
        let settings = DockEchoSettings.isolated(defaults)
        let (app, tools) = settings.isolatedHost()
        let menu = app.startCommands()
        defer { app.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
        let existing = Set(NSApp.windows)
        let owner = DockEchoSettingsWindow(settings: settings)
        defer { withExtendedLifetime(owner) {} }
        let window = try XCTUnwrap(NSApp.windows.first { !existing.contains($0) && $0.title == SettingsWindowText.title })
        defer { window.close() }
        window.appearance = NSAppearance(named: reopening ? .darkAqua : .aqua)
        window.setContentSize(reopening ? SettingsWindowLayout.minimumSize : SettingsWindowLayout.size)
        let content = try XCTUnwrap(window.contentView)
        func layout() {
            content.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            content.layoutSubtreeIfNeeded()
        }
        func descendants(_ node: NSView) -> [NSView] { [node] + node.subviews.flatMap(descendants) }
        func controls<T: NSControl>(_ type: T.Type) -> [T] {
            descendants(content).compactMap { $0 as? T }.sorted {
                $0.convert($0.bounds, to: nil).midY > $1.convert($1.bounds, to: nil).midY
            }
        }
        layout()
        let sidebar = try XCTUnwrap(controls(NSTableView.self).first)
        XCTAssertEqual(sidebar.numberOfRows, 10)
        for (index, category) in SettingsCategory.allCases.enumerated() {
            sidebar.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
            sidebar.scrollRowToVisible(index)
            layout()
            XCTAssertEqual(sidebar.selectedRow, index)
            XCTAssertFalse(window.isVisible)
            try capture(content, page: index, dark: reopening)
            let toggles = controls(NSSwitch.self)
            let pickers = controls(NSPopUpButton.self)
            let reader = settings.controller.defaults
            func edit(_ index: Int, initiallyOn: Bool = false) throws {
                let toggle = try XCTUnwrap(toggles.indices.contains(index) ? toggles[index] : nil, category.rawValue)
                XCTAssertEqual(toggle.state, initiallyOn != reopening ? .on : .off, category.rawValue)
                if !reopening {
                    XCTAssertTrue(toggle.isEnabled)
                    toggle.performClick(nil)
                    layout()
                }
            }
            switch category {
            case .general:
                XCTAssertEqual(toggles.count, 7)
                XCTAssertFalse(reader.offscreenEnabled || reader.offscreenKeepSize)
                try edit(1)
                XCTAssertEqual(menu.item(withTitle: GeneralPreference.openOnClickedDisplay.title)?.state, .on)
                if !reopening {
                    let item = try XCTUnwrap(menu.item(withTitle: GeneralPreference.showWindowPreviews.title))
                    XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item))
                    layout()
                    XCTAssertEqual(toggles[3].state, .off)
                    try edit(3)
                    XCTAssertTrue(settings.previews.enabled)
                    XCTAssertEqual(item.state, .on)
                }
                let duration = try XCTUnwrap(pickers.first)
                if !reopening {
                    XCTAssertEqual(duration.titleOfSelectedItem, "10 秒")
                    let options = try XCTUnwrap(duration.menu)
                    let choice = try XCTUnwrap(options.item(withTitle: "20 秒"))
                    options.performActionForItem(at: options.index(of: choice))
                    layout()
                }
                try edit(4, initiallyOn: true)
                XCTAssertFalse(reader.moveUndoEnabled)
                XCTAssertFalse(duration.isEnabled)
                XCTAssertEqual(reader.moveUndoDuration, 20)
                XCTAssertEqual(duration.titleOfSelectedItem, "20 秒")
            case .projects:
                let limit = try XCTUnwrap(pickers.first)
                if !reopening {
                    XCTAssertTrue(limit.selectItem(withTag: 0))
                    XCTAssertTrue(limit.sendAction(limit.action, to: limit.target))
                }
                XCTAssertEqual(limit.selectedTag(), 0)
                try edit(4)
                XCTAssertTrue(reader.bool(forKey: ProjectMenuPreference.pinningKey))
                let launch = try XCTUnwrap(SettingsSearchIndex.item("launch-groups"))
                let enable = try XCTUnwrap(SettingsSearchLocation(launch, in: content)?.control as? NSSwitch)
                try edit(XCTUnwrap(toggles.firstIndex(of: enable)))
                XCTAssertTrue(settings.controller.panels.launchGroups.enabled)
            case .applications:
                try edit(0)
                XCTAssertTrue(reader.bool(forKey: AppShortcutConstants.enabledKey))
            case .previews:
                // Additional preview options can move the pair switch without
                // changing its meaning. Exercise the requested row, not its neighbor.
                func editPreview(_ key: String, initiallyOn: Bool = false) throws {
                    let item = try XCTUnwrap(SettingsSearchIndex.item(key))
                    let toggle = try XCTUnwrap(SettingsSearchLocation(item, in: content)?.control as? NSSwitch, key)
                    try edit(XCTUnwrap(toggles.firstIndex(of: toggle)), initiallyOn: initiallyOn)
                }
                XCTAssertEqual(toggles.count, 9)
                try editPreview("skip-single")
                XCTAssertTrue(settings.previews.skipSingle)
                try editPreview("pins")
                try editPreview("pins-on-copies", initiallyOn: true)
                XCTAssertTrue(reader.windowPinsEnabled)
                XCTAssertFalse(reader.windowPinsOnCopies)
                let side = try XCTUnwrap(pickers.last)
                if !reopening {
                    XCTAssertFalse(side.isEnabled)
                    XCTAssertEqual(side.titleOfSelectedItem, "右侧")
                }
                try editPreview("pair")
                XCTAssertTrue(side.isEnabled)
                if !reopening {
                    let options = try XCTUnwrap(side.menu)
                    let left = try XCTUnwrap(options.item(withTitle: "左侧"))
                    options.performActionForItem(at: options.index(of: left))
                    layout()
                }
                XCTAssertTrue(settings.previews.pairEnabled)
                XCTAssertEqual(settings.previews.pairSide, .left)
                XCTAssertEqual(side.titleOfSelectedItem, "左侧")
            case .privacy:
                XCTAssertEqual(toggles.first?.state, .off)
                try edit(1)
                XCTAssertTrue(settings.privacy.paused)
                try edit(2)
                XCTAssertTrue(settings.privacy.noScreenCapture)
                try edit(4)
                XCTAssertEqual(settings.privacy.rules.excludedDisplays, ["SAMPLE"])
            case .displays:
                let item = try XCTUnwrap(SettingsSearchIndex.item("enabled"))
                let toggle = try XCTUnwrap(SettingsSearchLocation(item, in: content)?.control as? NSSwitch)
                try edit(XCTUnwrap(toggles.firstIndex(of: toggle)), initiallyOn: true)
                let key = try XCTUnwrap(DisplayChoice.connected().first?.id)
                XCTAssertFalse(DisplayPreferences.load(for: key, defaults: reader).isEnabled)
            case .files:
                // SwiftUI's backing NSSwitch instances can have no native AX label.
                // Identify each by its unique binding in this isolated domain, then
                // restore and click the real switch. Never click a neighbouring row.
                func editFile(_ key: String, initiallyOn: Bool = false, update: ((Bool) -> Void)? = nil) throws {
                    let set = update ?? { reader.set($0, forKey: key) }
                    let current = initiallyOn != reopening
                    XCTAssertEqual(reader.object(forKey: key) as? Bool ?? initiallyOn, current, key)
                    let original = toggles.map(\.state)
                    set(!current)
                    layout()
                    let matches = toggles.indices.filter { toggles[$0].state != original[$0] }
                    set(current)
                    layout()
                    XCTAssertEqual(matches.count, 1, key)
                    let index = try XCTUnwrap(matches.first, key)
                    XCTAssertEqual(original[index], current ? .on : .off, key)
                    try edit(index, initiallyOn: initiallyOn)
                }
                try editFile(FileTrayConstants.openWithDropKey, initiallyOn: true)
                XCTAssertFalse(reader.openFilesOnDrop)
                let dwell = try XCTUnwrap(pickers.first { $0.itemTitles.contains("0.9 秒") })
                if !reopening {
                    XCTAssertFalse(dwell.isEnabled)
                    XCTAssertEqual(dwell.titleOfSelectedItem, "0.6 秒")
                }
                try editFile(DragWindowDefaults.enabled)
                XCTAssertTrue(reader.dragWindowsEnabled)
                XCTAssertTrue(dwell.isEnabled)
                if !reopening {
                    let menu = try XCTUnwrap(dwell.menu)
                    let option = try XCTUnwrap(menu.item(withTitle: "0.9 秒"))
                    menu.performActionForItem(at: menu.index(of: option))
                    layout()
                }
                XCTAssertEqual(reader.dragWindowDelay, 0.9)
                XCTAssertEqual(dwell.titleOfSelectedItem, "0.9 秒")
                try editFile(FileTrayConstants.enabledKey)
                try editFile(FolderPreviewDefaults.enabled) { settings.folders.enabled = $0 }
                XCTAssertFalse(reader.trayCopyEnabled)
                XCTAssertTrue(settings.folders.enabled)
                XCTAssertTrue(settings.system.shortcuts.trayEnabled)
                XCTAssertEqual(menu.item(withTitle: FileTrayConstants.menuTitle)?.isHidden, false)
            case .mouse:
                XCTAssertEqual(pickers.count, 8)
                let picker = try XCTUnwrap(pickers.first)
                if !reopening {
                    let target = picker.indexOfItem(withTitle: MouseAction.originalScreen.title)
                    let menu = try XCTUnwrap(picker.menu)
                    _ = try XCTUnwrap(menu.item(at: target)?.action)
                    menu.performActionForItem(at: target)
                    layout()
                }
                XCTAssertEqual(picker.titleOfSelectedItem, MouseAction.originalScreen.title)
            case .system:
                try edit(1)
                let scope = try XCTUnwrap(controls(NSPopUpButton.self).first)
                if !reopening {
                    XCTAssertEqual(scope.titleOfSelectedItem, "全部应用")
                    let options = try XCTUnwrap(scope.menu)
                    let front = try XCTUnwrap(options.item(withTitle: "仅前台应用"))
                    options.performActionForItem(at: options.index(of: front))
                    layout()
                }
                XCTAssertTrue(reader.windowSearchEnabled && reader.windowSearchFrontOnly)
                XCTAssertEqual(scope.titleOfSelectedItem, "仅前台应用")
                let search = try XCTUnwrap(controls(ShortcutRecordButton.self).first { $0.command == .openWindowSearch })
                XCTAssertTrue(search.isEnabled)
                if !reopening {
                    search.performClick(nil)
                    let key = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.option, .command],
                        timestamp: 0, windowNumber: window.windowNumber, context: nil,
                        characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 2))
                    XCTAssertTrue(window.performKeyEquivalent(with: key))
                    layout()
                }
                XCTAssertEqual(settings.system.shortcuts.choices[.openWindowSearch]?.key.label, "⌥⌘D")
                let recorder = try XCTUnwrap(controls(NSButton.self).first { $0.title == "录制…" })
                recorder.performClick(nil)
                XCTAssertNotNil(settings.system.shortcuts.recording)
            case .tools:
                XCTAssertNil(settings.system.shortcuts.recording)
                try edit(0)
                XCTAssertTrue(tools.isEnabled)
                XCTAssertEqual(menu.item(withTitle: ToolLayout.menuTitle)?.isHidden, false)
            }
        }
    }

    private func capture(_ content: NSView, page: Int, dark: Bool) throws {
        guard ProcessInfo.processInfo.environment["DOCKECHO_CAPTURE_SETTINGS"] == "1" else { return }
        let bitmap = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
        content.cacheDisplay(in: content.bounds, to: bitmap)
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let output = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(".build/dcb9-suite/settings")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let name = String(format: "%02d", page + 1) + (dark ? "-dark.png" : "-light.png")
        try png.write(to: output.appendingPathComponent(name))
    }
}
