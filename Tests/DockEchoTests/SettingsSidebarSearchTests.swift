import AppKit
import XCTest
@testable import DockEcho

@MainActor
private final class SearchSettingsUI {
    let settings: DockEchoSettings
    let owner: DockEchoSettingsWindow
    let ui: LaunchGroupUI
    let content: NSView
    let categories: NSTableView
    let field: NSSearchField
    let scope: NSSegmentedControl
    var window: NSWindow { ui.window }
    var reading = true
    private var announcements: [String] = []

    init(_ defaults: UserDefaults, choose: SettingsTransfer.Choose? = nil) throws {
        _ = NSApplication.shared
        settings = DockEchoSettings.isolated(defaults)
        settings.system.shortcuts.start(pinSets: settings.controller.panels.pinSets)
        let existing = Set(NSApp.windows)
        owner = DockEchoSettingsWindow(settings: settings, chooseSettingsFile: choose)
        let window = try XCTUnwrap(NSApp.windows.first { !existing.contains($0) && $0.title == SettingsWindowText.title })
        let ui = LaunchGroupUI(window: window)
        self.ui = ui
        content = try XCTUnwrap(window.contentView)
        categories = try XCTUnwrap(ui.controls(NSTableView.self).first)
        field = try XCTUnwrap(ui.controls(NSSearchField.self).first)
        scope = try XCTUnwrap(ui.controls(NSSegmentedControl.self).first { $0.label(forSegment: 1) == "本页" })
        window.setContentSize(SettingsWindowLayout.minimumSize)
        ui.settle()
    }

    func close() {
        window.close()
        settings.system.shortcuts.stop()
    }

    func collectAnnouncements() throws {
        let search = try XCTUnwrap((window as? SettingsSearchWindow)?.search)
        search.shouldAnnounceResults = { [weak self] _ in self?.reading == true }
        search.postAccessibility = { [weak self] element, name, info in
            XCTAssertTrue(element as? NSWindow === self?.window)
            XCTAssertEqual(name, .announcementRequested)
            XCTAssertEqual(info?[.priority] as? Int, NSAccessibilityPriorityLevel.medium.rawValue)
            XCTAssertEqual(info?.count, 2)
            self?.announcements.append(info?[.announcement] as? String ?? "")
        }
    }

    func expectAnnouncements(_ expected: [String], file: StaticString = #filePath, line: UInt = #line) {
        RunLoop.main.run(until: Date().addingTimeInterval(SettingsSearchStyle.queryDelay + 0.1))
        XCTAssertEqual(announcements, expected, file: file, line: line)
        announcements.removeAll()
    }

    func event(_ text: String, _ code: UInt16, flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text,
            isARepeat: false, keyCode: code))
    }

    func key(_ text: String, _ code: UInt16) throws {
        window.sendEvent(try event(text, code, flags: code >= 125 ? [.numericPad, .function] : []))
        ui.settle()
    }

    @discardableResult
    func type(_ text: String) throws -> NSTableView {
        let find = try event("f", 3, flags: .command)
        XCTAssertTrue(window.performKeyEquivalent(with: find))
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.insertText(text, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        ui.settle()
        XCTAssertEqual(field.stringValue, text)
        return try XCTUnwrap(ui.controls(NSTableView.self).first { $0.accessibilityLabel() == "设置搜索结果" })
    }

    func target(_ key: String) throws -> SettingsSearchLocation {
        let item = try XCTUnwrap(SettingsSearchIndex.item(key))
        let location = try XCTUnwrap(SettingsSearchLocation(item, in: content), key)
        let selected = categories.rect(ofRow: categories.selectedRow)
        XCTAssertTrue(categories.visibleRect.contains(selected.insetBy(dx: 2, dy: 1)), "Clipped category: " + key)
        let highlight = try XCTUnwrap(location.row.subviews.first {
            $0.identifier?.rawValue == SettingsSearchStyle.prefix + "highlight"
        }, key)
        let scroll = try XCTUnwrap(highlight.enclosingScrollView)
        let rect = highlight.convert(highlight.bounds, to: scroll.contentView)
        XCTAssertTrue(scroll.contentView.bounds.contains(rect.insetBy(dx: 1, dy: 1)), key)
        return location
    }
}

@MainActor
final class SettingsSidebarSearchTests: XCTestCase {
    func testVoiceOverDistinguishesDelaysWithoutLeavingTheFieldAndReturnOnlyAnnouncesTheJump() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        f.defaults.set(true, forKey: FolderPreviewDefaults.enabled)
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        try screen.collectAnnouncements()
        let before = f.defaults.persistentDomain(forName: f.suite) as NSDictionary?
        let table = try screen.type("显示延迟")
        let editor = try XCTUnwrap(screen.field.currentEditor())
        let first = "全部，共 2 项。第 1 项，显示延迟，窗口预览。"
        screen.expectAnnouncements([first])
        try screen.key("\u{f701}", 125)
        screen.expectAnnouncements(["全部，共 2 项。第 2 项，显示延迟，文件与暂存，文件夹。"])
        XCTAssertTrue(screen.window.firstResponder === editor)
        XCTAssertEqual(table.selectedRow, 1)
        try screen.key("\u{f701}", 125)
        screen.expectAnnouncements([])
        try screen.key("\u{f700}", 126)
        screen.expectAnnouncements([first])
        XCTAssertTrue(screen.window.firstResponder === editor)
        screen.window.sendEvent(try screen.event("\u{f701}", 125, flags: [.numericPad, .function]))
        try screen.key("\r", 36)
        screen.expectAnnouncements(["显示延迟，文件与暂存 › 文件夹"])
        XCTAssertTrue(screen.window.firstResponder === (try screen.target("folder-delay")).control)
        XCTAssertEqual(before, f.defaults.persistentDomain(forName: f.suite) as NSDictionary?)
    }

    func testVoiceOverCoalescesCommittedTextAndReportsScopeWithoutReadingTheQuery() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        try screen.collectAnnouncements()
        let before = f.defaults.persistentDomain(forName: f.suite) as NSDictionary?
        let table = try screen.type("显")
        let editor = try XCTUnwrap(screen.field.currentEditor() as? NSTextView)
        for character in "示延迟" {
            editor.insertText(String(character), replacementRange: editor.selectedRange())
        }
        let first = "全部，共 2 项。第 1 项，显示延迟，窗口预览。"
        screen.expectAnnouncements([first])
        screen.field.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification,
                                                                  object: screen.field))
        screen.expectAnnouncements([])
        screen.scope.selectedSegment = 1
        XCTAssertTrue(screen.scope.sendAction(screen.scope.action, to: screen.scope.target))
        screen.expectAnnouncements(["本页，没有匹配的设置。"])
        XCTAssertEqual(table.numberOfRows, 0)
        screen.scope.selectedSegment = 0
        XCTAssertTrue(screen.scope.sendAction(screen.scope.action, to: screen.scope.target))
        screen.expectAnnouncements([first])
        for index in [1, 0] {
            screen.scope.selectedSegment = index
            XCTAssertTrue(screen.scope.sendAction(screen.scope.action, to: screen.scope.target))
        }
        screen.expectAnnouncements([])
        try screen.type("/sample/PRIVATE-34")
        screen.expectAnnouncements(["全部，没有匹配的设置。"])
        try screen.type("窗口")
        let ime = try XCTUnwrap(screen.field.currentEditor() as? NSTextView)
        ime.setMarkedText("xian", selectedRange: NSRange(location: 4, length: 0),
                          replacementRange: NSRange(location: 0, length: ime.string.utf16.count))
        XCTAssertTrue(ime.hasMarkedText())
        screen.expectAnnouncements([])
        ime.insertText("显示延迟", replacementRange: ime.markedRange())
        XCTAssertFalse(ime.hasMarkedText())
        screen.expectAnnouncements([first])
        XCTAssertEqual(before, f.defaults.persistentDomain(forName: f.suite) as NSDictionary?)
    }

    func testVoiceOverChecksTheReaderAtBothEndsAndCancelsWhenLeavingSearch() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        try screen.collectAnnouncements()
        screen.reading = false
        let table = try screen.type("显示延迟")
        try screen.key("\u{f701}", 125)
        screen.reading = true
        screen.expectAnnouncements([])
        try screen.type("显示延迟")
        screen.reading = false
        screen.expectAnnouncements([])
        screen.reading = true
        try screen.type("显示延迟")
        XCTAssertTrue(screen.window.makeFirstResponder(table))
        XCTAssertTrue(screen.window.performKeyEquivalent(with: try screen.event("f", 3, flags: .command)))
        screen.expectAnnouncements([])
        try screen.type("显示延迟")
        try screen.key("\u{1b}", 53)
        screen.expectAnnouncements([])
        try screen.type("显示延迟")
        screen.window.close()
        screen.expectAnnouncements([])
        XCTAssertTrue(screen.field.stringValue.isEmpty)
    }

    func testVoiceOverDropsPendingFeedbackAcrossRecordingImportAndPresentation() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        f.defaults.set(false, forKey: PreviewPrivacyKeys.presentation)
        var finish: ((URL?) -> Void)?
        let screen = try SearchSettingsUI(f.defaults) { _, _, reply in finish = reply }
        defer { screen.close() }
        try screen.collectAnnouncements()
        let before = f.defaults.persistentDomain(forName: f.suite) as NSDictionary?
        try screen.type("显示延迟")
        screen.settings.system.shortcuts.beginRecording(.toggleCopies)
        XCTAssertFalse(screen.field.isEnabled)
        screen.settings.system.shortcuts.cancelRecording()
        screen.expectAnnouncements([])
        try screen.type("显示延迟")
        try screen.ui.click("导入预览…")
        XCTAssertFalse(screen.field.isEnabled)
        try XCTUnwrap(finish)(nil)
        screen.expectAnnouncements([])
        try screen.type("显示延迟")
        screen.settings.privacy.presentationProtected = true
        screen.settings.privacy.presentationProtected = false
        screen.expectAnnouncements([])
        XCTAssertEqual(before, f.defaults.persistentDomain(forName: f.suite) as NSDictionary?)
        try screen.type("显示延迟")
        screen.expectAnnouncements(["全部，共 2 项。第 1 项，显示延迟，窗口预览。"])
    }

    func testOrganizeSearchExplainsTheMenuWithoutEnablingPinsOrStartingADrag() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        let panels = screen.settings.controller.panels
        let destination = try screen.find("整理工具集", at: "pin-sets", page: .displays, in: f)
        let toggle = try XCTUnwrap(destination.control as? NSSwitch)
        XCTAssertTrue(screen.window.firstResponder === toggle)
        XCTAssertFalse(panels.pinSets.enabled)
        panels.pinSets.setEnabled(true)
        screen.ui.settle()
        _ = try screen.find("固定应用 拖动", at: "pin-sets", page: .displays, in: f)
        XCTAssertNil(panels.organizer)
        XCTAssertFalse(f.defaults.bool(forKey: CopyPinSwapDefaults.enabled))
    }

    func testSystemPinSearchFocusesTheEntryWithoutOpeningOrSelectingAnything() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        let store = screen.settings.controller.panels.pinSets
        _ = try screen.find("从系统固定项新建", at: "pin-sets", page: .displays, in: f)
        XCTAssertFalse(store.enabled)
        store.setEnabled(true)
        let location = try screen.find("Dock 导入", at: "system-pins", page: .displays, in: f)
        let button = try XCTUnwrap(location.control as? NSButton)
        XCTAssertEqual(button.title, "从系统固定项新建…")
        XCTAssertTrue(screen.window.firstResponder === button)
        XCTAssertNil(screen.window.attachedSheet)
        XCTAssertTrue(store.groups.isEmpty)
        XCTAssertNil(store.selected)
    }

    func testRepairSearchExplainsPrerequisitesAndFocusesOnlyFirstMissingPin() throws {
        let f = ShortcutFixture(), apps = ToolApplications()
        defer { f.cleanUp(); apps.clean() }
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        let sets = screen.settings.controller.panels.pinSets
        _ = try screen.find("重新选择", at: "pin-sets", page: .displays, in: f)
        sets.setEnabled(true)
        _ = try screen.find("修复", at: "global-pins", page: .displays, in: f)
        sets.create()
        let id = try XCTUnwrap(sets.active?.id)
        for i in 1...3 { sets.add(try apps.make("应用 \(i)", identifier: "test.\(i)"), to: id) }
        _ = try screen.find("失效应用", at: "pin-apps", page: .displays, in: f)
        XCTAssertTrue(screen.ui.controls(NSTextField.self).contains {
            !$0.isHiddenOrHasHiddenAncestor && $0.stringValue.contains("没有失效应用")
        })
        let group = try XCTUnwrap(sets.active)
        for target in group.applications.dropFirst() {
            try FileManager.default.moveItem(at: target.url, to: target.url.appendingPathExtension("old"))
        }
        sets.select(nil)
        sets.select(id)
        let row = try screen.find("重新选择", at: PinSetDefaults.repairKey, page: .displays, in: f)
        let button = try XCTUnwrap(row.control as? NSButton)
        XCTAssertTrue(screen.window.firstResponder === button)
        XCTAssertEqual(button.accessibilityLabel(), "重新选择第 2 位的应用")
        XCTAssertEqual(screen.ui.controls(NSButton.self).filter { $0.title == PinSetDefaults.repairTitle }.count, 2)
        let retained = try XCTUnwrap((button.target as? SettingsButton.Coordinator)?.action)
        let generation = sets.repairGeneration
        screen.settings.privacy.presentationProtected = true
        screen.ui.settle()
        XCTAssertNil(button.window)
        screen.settings.privacy.presentationProtected = false
        retained()
        XCTAssertEqual(sets.repairGeneration, generation)
    }

    func testShelfShadowHasOneGlobalDestinationAndUpdatesTheExistingPreview() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        let portable = PortableSetting.snapshot(f.defaults)
        let matches = SettingsSearchIndex.results(for: "底板投影")
        XCTAssertEqual(matches.map(\.section), ["所有副本的外观"])
        let key = try XCTUnwrap(matches.first?.key)
        let row = try screen.find("底板投影", at: key, page: .displays, in: f)
        let picker = try XCTUnwrap(row.control as? NSSegmentedControl)
        XCTAssertTrue(screen.window.firstResponder === picker)
        XCTAssertEqual((0..<picker.segmentCount).map { picker.label(forSegment: $0) }, ["无", "轻柔"])
        XCTAssertEqual(picker.selectedSegment, 0)
        let shelf = try XCTUnwrap(screen.ui.controls(DockShelfView.self).first)
        let frame = shelf.frame
        func hasShadow() -> Bool {
            shelf.superview?.layer?.sublayers?.contains { $0.shadowPath != nil } == true
        }
        XCTAssertFalse(hasShadow())
        try screen.key("\u{f703}", 124)
        try screen.key(" ", 49)
        XCTAssertEqual(picker.selectedSegment, 1)
        XCTAssertEqual(DockShelfShadow.load(defaults: f.defaults), .soft)
        XCTAssertTrue(hasShadow())
        XCTAssertEqual(PortableSetting.snapshot(f.defaults), portable)
        XCTAssertTrue(screen.ui.controls(DockShelfView.self).first === shelf)
        XCTAssertEqual(shelf.frame, frame)
        let reset = try screen.find("恢复默认外观", at: "reset-style", page: .displays, in: f)
        XCTAssertTrue(reset.enabled)
        try screen.key(" ", 49)
        XCTAssertNil(f.defaults.object(forKey: DockShelfShadow.key))
        XCTAssertFalse(hasShadow())
        XCTAssertEqual(picker.selectedSegment, 0)
    }

    func testRunningMarkKeyboardSelectionIsLocalAndResettableOnItsOwn() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        let portable = PortableSetting.snapshot(f.defaults)
        let row = try screen.find("隐藏时空心", at: "running-mark", page: .displays, in: f)
        let picker = try XCTUnwrap(row.control as? NSSegmentedControl)
        XCTAssertTrue(screen.window.firstResponder === picker)
        XCTAssertEqual(picker.selectedSegment, 0)
        try screen.key("\u{f703}", 124)
        try screen.key(" ", 49)
        XCTAssertEqual(picker.selectedSegment, 1)
        XCTAssertEqual(RunningAppMark.load(defaults: f.defaults), .hollowWhenHidden)
        XCTAssertEqual(PortableSetting.snapshot(f.defaults), portable)
        let reset = try screen.find("恢复默认外观", at: "reset-style", page: .displays, in: f)
        XCTAssertTrue(reset.enabled)
        try screen.key(" ", 49)
        XCTAssertNil(f.defaults.object(forKey: RunningAppMark.key))
        XCTAssertEqual(picker.selectedSegment, 0)
    }

    func testNativeFullScreenSearchAndKeyboardEditOnlyTheSelectedDisplay() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let a = DisplayChoice(id: UUID().uuidString, name: "工作屏", frame: .zero)
        let b = DisplayChoice(id: UUID().uuidString, name: a.name, frame: .zero)
        let screens = [a, b]
        let existing = DisplayPreferences(autohide: true, hideOnOverlap: true)
        existing.save(for: b.id, defaults: f.defaults)
        let portable = PortableSetting.snapshot(f.defaults)
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        screen.owner.connectedDisplays = { screens }
        _ = try screen.find("选择显示器", at: "screen", page: .displays, in: f)
        try screen.ui.choose(b.label(in: screens))
        for query in ["原生全屏", "全屏隐藏"] {
            let row = try screen.find(query, at: "native-full-screen", page: .displays, in: f)
            let toggle = try XCTUnwrap(row.control as? NSSwitch)
            XCTAssertTrue(toggle.isEnabled)
            XCTAssertTrue(screen.window.firstResponder === toggle)
            XCTAssertEqual(toggle.accessibilityLabel(), "原生全屏时收起副本")
            XCTAssertEqual(toggle.accessibilityHelp(), DisplayPreferenceConstants.fullScreenDetail)
            let opening = query == "原生全屏"
            XCTAssertEqual(toggle.state, opening ? .off : .on)
            try screen.key(" ", 49)
            var expected = existing
            expected.hideInFullScreen = opening
            XCTAssertEqual(DisplayPreferences.load(for: b.id, defaults: f.defaults), expected)
            XCTAssertNil(f.defaults.object(forKey: DisplayPreferenceConstants.keyPrefix + a.id))
            XCTAssertEqual(PortableSetting.snapshot(f.defaults), portable)
        }
    }

    func testNativeFullScreenSearchWithTemporaryIDPointsToScreenPickerWithoutWriting() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        let temporary = DisplayChoice(id: "42", name: "临时", frame: .zero)
        let stable = DisplayChoice(id: UUID().uuidString, name: "工作屏", frame: .zero)
        screen.owner.connectedDisplays = { [temporary, stable] }
        let row = try screen.find("全屏让位", at: "screen", page: .displays, in: f)
        XCTAssertTrue(screen.window.firstResponder === row.control)
        let item = try XCTUnwrap(SettingsSearchIndex.item("native-full-screen"))
        XCTAssertFalse(try XCTUnwrap(SettingsSearchLocation(item, in: screen.content)).enabled)
        XCTAssertNil(f.defaults.object(forKey: DisplayPreferenceConstants.keyPrefix + temporary.id))
    }

    func testAutohideDelaySearchFindsThePrerequisiteThenEditsOnlyTheSelectedCopy() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        let a = DisplayChoice(id: UUID().uuidString, name: "Studio A", frame: .zero)
        let b = DisplayChoice(id: UUID().uuidString, name: "Studio B", frame: .zero)
        screen.owner.connectedDisplays = { [a, b] }
        for (query, key) in [("出现延迟", "autohide"), ("出现延迟", DockRevealDelay.searchKey),
                             ("收起延迟", DockRetractDelay.searchKey)] {
            let row = try screen.find(query, at: key, page: .displays, in: f)
            let picker = try XCTUnwrap(row.control as? NSSegmentedControl)
            XCTAssertTrue(screen.window.firstResponder === picker)
            XCTAssertEqual(picker.selectedSegment, 0)
            try screen.key("\u{f703}", 124)
            try screen.key(" ", 49)
        }
        let profile = DisplayPreferences(autohide: true, revealDelay: .immediate, retractDelay: .ms400)
        XCTAssertEqual(DisplayPreferences.load(for: a.id, defaults: f.defaults), profile)
        XCTAssertNil(f.defaults.object(forKey: DisplayPreferenceConstants.keyPrefix + b.id))
        let overlap = try screen.find("窗口重叠时隐藏", at: "overlap", page: .displays, in: f)
        try XCTUnwrap(overlap.control as? NSSwitch).performClick(nil)
        screen.ui.settle()
        _ = try screen.find("收起延迟", at: "overlap", page: .displays, in: f)
        var retained = profile
        retained.hideOnOverlap = true
        XCTAssertEqual(DisplayPreferences.load(for: a.id, defaults: f.defaults), retained)
    }

    func testSeamSearchFollowsAutohideAndPreservesTheSelectedMinimumWhileOff() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        let a = DisplayChoice(id: UUID().uuidString, name: "Studio", frame: .zero)
        let b = DisplayChoice(id: UUID().uuidString, name: "Studio", frame: .zero)
        screen.owner.connectedDisplays = { [a, b] }
        let portable = PortableSetting.snapshot(f.defaults)
        let initial = try screen.find("减少跨屏误触", at: "autohide", page: .displays, in: f)
        XCTAssertEqual((initial.control as? NSSegmentedControl)?.selectedSegment, 0)
        try screen.key("\u{f703}", 124)
        try screen.key(" ", 49)
        let row = try screen.find("接缝最短停留", at: "seam-dwell", page: .displays, in: f)
        let picker = try XCTUnwrap(row.control as? NSSegmentedControl)
        XCTAssertTrue(screen.window.firstResponder === picker)
        XCTAssertEqual((0..<picker.segmentCount).map { picker.label(forSegment: $0) }, ["0.1 秒", "0.15 秒", "0.3 秒"])
        XCTAssertEqual(picker.selectedSegment, 1)
        try screen.key("\u{f703}", 124)
        try screen.key(" ", 49)
        let toggle = try screen.find("跨屏误触", at: "seam-protection", page: .displays, in: f)
        let protection = try XCTUnwrap(toggle.control as? NSSwitch)
        XCTAssertEqual(protection.state, .on)
        protection.performClick(nil)
        screen.ui.settle()
        XCTAssertFalse(picker.isEnabled)
        XCTAssertNil(DisplayPreferences.load(for: a.id, defaults: f.defaults).applying(to: DockSettings()).seamDwell)
        let prerequisite = try screen.find("接缝最短停留", at: "seam-protection", page: .displays, in: f)
        try XCTUnwrap(prerequisite.control as? NSSwitch).performClick(nil)
        screen.ui.settle()
        XCTAssertTrue(picker.isEnabled)
        XCTAssertEqual(picker.selectedSegment, 2)
        XCTAssertEqual(DisplayPreferences.load(for: a.id, defaults: f.defaults).applying(to: DockSettings()).seamDwell, .ms300)
        let overlap = try screen.find("窗口重叠时隐藏", at: "overlap", page: .displays, in: f)
        try XCTUnwrap(overlap.control as? NSSwitch).performClick(nil)
        screen.ui.settle()
        _ = try screen.find("跨屏误触", at: "overlap", page: .displays, in: f)
        _ = try screen.find("接缝最短停留", at: "overlap", page: .displays, in: f)
        XCTAssertFalse(protection.isEnabled)
        XCTAssertFalse(picker.isEnabled)
        XCTAssertNil(f.defaults.object(forKey: DisplayPreferenceConstants.keyPrefix + b.id))
        XCTAssertEqual(PortableSetting.snapshot(f.defaults), portable)
    }

    func testShiftTraySearchRequiresTrayAndKeepsGestureLocal() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        XCTAssertEqual(SettingsSearchIndex.results(for: "Shift 暂存").first?.key, "tray-shift")
        let master = try screen.find("暂存落点", at: "tray", page: .files, in: f)
        XCTAssertFalse(f.defaults.fileTrayEnabled)
        try XCTUnwrap(master.control as? NSSwitch).performClick(nil)
        screen.ui.settle()
        let before = PortableSetting.snapshot(f.defaults)
        let row = try screen.find("⇧", at: "tray-shift", page: .files, in: f)
        let toggle = try XCTUnwrap(row.control as? NSSwitch)
        XCTAssertTrue(screen.window.firstResponder === toggle)
        XCTAssertEqual(toggle.state, .off)
        XCTAssertTrue(toggle.accessibilityLabel()?.contains("Shift") == true)
        XCTAssertTrue(toggle.accessibilityHelp()?.contains("辅助功能") == true)
        try screen.key(" ", 49)
        XCTAssertEqual(toggle.state, .on)
        XCTAssertTrue(f.defaults.canUseShiftTray)
        XCTAssertFalse(f.defaults.canUseTrayClipboard)
        XCTAssertFalse(f.defaults.dragWindowsEnabled)
        XCTAssertEqual(PortableSetting.snapshot(f.defaults), before)
    }

    func testTrayClipboardSearchGoesToTrayFirstAndOnlyEnablesLocalEditing() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        XCTAssertEqual(SettingsSearchIndex.results(for: "剪贴板").first?.key, "tray-clipboard")
        let master = try screen.find("剪贴板", at: "tray", page: .files, in: f)
        XCTAssertEqual((master.control as? NSSwitch)?.state, .off)
        try XCTUnwrap(master.control as? NSSwitch).performClick(nil)
        screen.ui.settle()
        let before = PortableSetting.snapshot(f.defaults)
        let row = try screen.find("⌘V", at: "tray-clipboard", page: .files, in: f)
        let toggle = try XCTUnwrap(row.control as? NSSwitch)
        XCTAssertTrue(screen.window.firstResponder === toggle)
        XCTAssertEqual(toggle.state, .off)
        XCTAssertTrue(toggle.accessibilityLabel()?.contains("文件引用") == true)
        XCTAssertTrue(toggle.accessibilityHelp()?.contains("替换系统剪贴板") == true)
        XCTAssertTrue(toggle.accessibilityHelp()?.contains("无法撤回") == true)
        try screen.key(" ", 49)
        XCTAssertTrue(f.defaults.canUseTrayClipboard)
        XCTAssertTrue(f.defaults.fileTrayEnabled)
        XCTAssertFalse(f.defaults.trayCopyEnabled)
        XCTAssertEqual(PortableSetting.snapshot(f.defaults), before)
    }

    func testShelfDropSearchRespectsPrerequisiteAndStaysLocal() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        let archive = PortableSetting.snapshot(f.defaults)
        let title = "拖到常用目录可复制文件"
        XCTAssertEqual(SettingsSearchIndex.results(for: title).first?.key, "shelf-copy")
        let enable = try screen.find(title, at: "shelf", page: .files, in: f)
        try XCTUnwrap(enable.control as? NSButton).performClick(nil)
        screen.ui.settle()
        let row = try screen.find("拖放 只复制", at: "shelf-copy", page: .files, in: f)
        let button = try XCTUnwrap(row.control as? NSButton)
        XCTAssertTrue(screen.window.firstResponder === button)
        XCTAssertEqual(button.title, title)
        XCTAssertEqual(button.state, .off)
        button.performClick(nil)
        screen.ui.settle()
        XCTAssertEqual(button.state, .on)
        XCTAssertEqual(ShelfFolders.load(f.defaults)?.copyOnDrop, true)
        XCTAssertFalse(f.defaults.fileTrayEnabled)
        XCTAssertFalse(f.defaults.trayCopyEnabled)
        XCTAssertEqual(PortableSetting.snapshot(f.defaults), archive)
    }

    func testFolderScopeSearchStopsAtPrerequisitesAndEditsOnlyTheSelectedRow() throws {
        let f = ShortcutFixture(), files = try TrayCopyFixture()
        defer { f.cleanUp() }
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        let sets = screen.settings.controller.panels.pinSets
        let name = ShelfFolderDefaults.scope
        let enable = try screen.find(name, at: "shelf", page: .files, in: f)
        XCTAssertFalse(sets.enabled)
        try XCTUnwrap(enable.control as? NSButton).performClick(nil)
        screen.ui.settle()
        _ = try screen.find("文件夹 固定工具集", at: "shelf-add", page: .files, in: f)
        let x = try ShelfFolder(files.folder("共享")), y = try ShelfFolder(files.folder("评审"))
        let shelf = ShelfFolders(enabled: true, folders: [x, y])
        XCTAssertTrue(shelf.save(replacing: ShelfFolders(enabled: true), in: f.defaults))
        sets.setEnabled(true)
        sets.create()
        let group = try XCTUnwrap(sets.active?.id)
        sets.rename(group, to: ShelfFolderDefaults.all)
        _ = try screen.find("全局工具集", at: "global-pins", page: .displays, in: f)
        let target = try screen.find(name, at: ShelfFolderDefaults.scopeKey, page: .files, in: f)
        let picker = try XCTUnwrap(target.control as? NSPopUpButton)
        XCTAssertTrue(screen.window.firstResponder === picker)
        XCTAssertEqual(picker.titleOfSelectedItem, ShelfFolderDefaults.all)
        let before = f.defaults.persistentDomain(forName: f.suite)
        let archive = PortableSetting.snapshot(f.defaults)
        let menu = try XCTUnwrap(picker.menu)
        menu.performActionForItem(at: try XCTUnwrap(menu.items.firstIndex { $0.title == "仅：全部副本" }))
        screen.ui.settle()
        XCTAssertTrue(screen.window.firstResponder === picker)
        var next = shelf
        next.folders[0].scope = .group(group)
        XCTAssertEqual(ShelfFolders.load(f.defaults), next)
        let other = f.defaults.persistentDomain(forName: f.suite)?.filter { $0.key != ShelfFolderDefaults.key }
        XCTAssertEqual(other as NSDictionary?, before?.filter { $0.key != ShelfFolderDefaults.key } as NSDictionary?)
        XCTAssertEqual(PortableSetting.snapshot(f.defaults), archive)
        sets.delete(group)
        sets.create()
        sets.rename(try XCTUnwrap(sets.active?.id), to: ShelfFolderDefaults.all)
        screen.ui.settle()
        XCTAssertEqual(picker.titleOfSelectedItem, ShelfFolderDefaults.missing)
        XCTAssertEqual(ShelfFolders.load(f.defaults), next)
        try XCTUnwrap(picker.menu).performActionForItem(at: 0)
        screen.ui.settle()
        XCTAssertEqual(ShelfFolders.load(f.defaults), shelf)
    }

    func testAppRuleSearchLocatesAddWithoutReadingOrChangingTheList() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let id = "example.private-lookup"
        f.defaults.set([id], forKey: PreviewPrivacyKeys.titleOnlyApplications)
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        let result = try screen.find("仅图标和标题", at: "exclude-app", page: .privacy, in: f)
        let button = try XCTUnwrap(result.control as? NSButton)
        XCTAssertEqual(button.title, "添加应用…")
        XCTAssertTrue(screen.window.firstResponder === button)
        XCTAssertEqual(try screen.type(id).numberOfRows, 0)
    }

    func testIconsOnlySearchTogglesLocalOverrideWithoutChangingPreviewChoices() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        let settings = screen.settings
        settings.previews.mode = .thumbnails
        settings.previews.magnify = true
        f.defaults.set(true, forKey: GeneralPreference.includePrimaryScreen.key)
        let archive = PortableSetting.snapshot(f.defaults)
        XCTAssertNil(f.defaults.object(forKey: PreviewPrivacyKeys.noScreenCapture))
        for (query, on) in [("不采集屏幕画面", true), ("只用图标和标题", false)] {
            let target = try screen.find(query, at: PreviewPrivacyKeys.captureSearchKey, page: .privacy, in: f)
            let toggle = try XCTUnwrap(target.control as? NSSwitch)
            XCTAssertTrue(screen.window.firstResponder === toggle)
            try screen.key(" ", 49)
            XCTAssertEqual(toggle.state, on ? .on : .off)
            XCTAssertEqual(settings.privacy.noScreenCapture, on)
            let reader = try XCTUnwrap(UserDefaults(suiteName: f.suite))
            XCTAssertEqual(PreviewPrivacy(defaults: reader).noScreenCapture, on)
            XCTAssertEqual(PreviewPreferences(defaults: reader).mode, .thumbnails)
            XCTAssertTrue(PreviewPreferences(defaults: reader).magnify)
            XCTAssertTrue(GeneralPreference.includePrimaryScreen.value(in: reader))
            XCTAssertEqual(PortableSetting.snapshot(reader), archive)
        }
    }

    func testPermissionSearchFocusAndRecheckNeverApplyASetting() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        let before = f.defaults.persistentDomain(forName: f.suite) as NSDictionary?
        let status = screen.settings.permissions
        _ = try screen.type("权限状态")
        try screen.key("\u{1b}", 53)
        XCTAssertTrue(screen.field.stringValue.isEmpty)
        for query in ["权限状态", "辅助功能", "屏幕录制"] {
            let location = try screen.find(query, at: PermissionStatusText.searchKey, page: .general, in: f)
            let button = try XCTUnwrap(location.control as? NSButton)
            XCTAssertEqual(button.title, "重新检查")
            XCTAssertTrue(screen.window.firstResponder === button)
        }
        status.thumbnailSucceeded()
        try screen.key(" ", 49)
        XCTAssertEqual(status.snapshot.thumbnail, .earlier)
        XCTAssertEqual(f.defaults.persistentDomain(forName: f.suite) as NSDictionary?, before)
    }

    func testCopySettingsSelectsTheSourceWithoutSavingOrGuessingByName() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        let a = DisplayChoice(id: UUID().uuidString, name: "同名屏幕", frame: NSRect(x: 0, y: 0, width: 960, height: 540))
        let b = DisplayChoice(id: UUID().uuidString, name: a.name, frame: a.frame.offsetBy(dx: 960, dy: 0))
        var displays = [a, b]
        screen.owner.connectedDisplays = { displays }
        DisplayPreferences(orientation: .right).save(for: b.id, defaults: f.defaults)
        let before = f.defaults.persistentDomain(forName: f.suite) as NSDictionary?

        func select(_ display: DisplayChoice, position: Int) throws {
            XCTAssertTrue(screen.owner.selectCopyDisplay(display.id))
            screen.ui.settle()
            let item = try XCTUnwrap(SettingsSearchIndex.item("screen"))
            let picker = try XCTUnwrap(SettingsSearchLocation(item, in: screen.content)?.control as? NSPopUpButton)
            XCTAssertEqual(picker.titleOfSelectedItem, display.label(in: displays))
            for (key, value) in [("position", position), (ShelfEditor.scopeKey, 1), (ShelfEditor.modeKey, 0)] {
                let item = try XCTUnwrap(SettingsSearchIndex.item(key))
                let control = try XCTUnwrap(SettingsSearchLocation(item, in: screen.content)?.control as? NSSegmentedControl)
                XCTAssertEqual(control.selectedSegment, value, key)
            }
        }
        try select(b, position: 3)
        try select(a, position: 0)
        displays = [b, a]
        try select(b, position: 3)
        try select(b, position: 3)
        XCTAssertEqual(f.defaults.persistentDomain(forName: f.suite) as NSDictionary?, before)
    }

    func testCopySettingsKeepsTheCurrentPageForDisconnectedAmbiguousOrTemporaryKeys() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        let original = DisplayChoice(id: UUID().uuidString, name: "副屏", frame: .zero)
        let other = DisplayChoice(id: UUID().uuidString, name: original.name, frame: .zero)
        let temporary = DisplayChoice(id: "42", name: original.name, frame: .zero)
        screen.owner.connectedDisplays = { [other, temporary] }
        XCTAssertFalse(screen.owner.selectCopyDisplay(original.id))
        XCTAssertFalse(screen.owner.selectCopyDisplay(temporary.id))
        screen.owner.connectedDisplays = { [other, original, original] }
        XCTAssertFalse(screen.owner.selectCopyDisplay(original.id))
        XCTAssertEqual(screen.categories.selectedRow, SettingsCategory.allCases.firstIndex(of: .general))

        // 初检后、创建页面前失去来源屏，不能让首屏变成可编辑的替代目标。
        var displays = [other, original]
        screen.owner.connectedDisplays = { defer { displays = [other] }; return displays }
        XCTAssertFalse(screen.owner.selectCopyDisplay(original.id))
        screen.ui.settle()
        let item = try XCTUnwrap(SettingsSearchIndex.item("position"))
        XCTAssertFalse(try XCTUnwrap(SettingsSearchLocation(item, in: screen.content)).enabled)
        XCTAssertTrue(f.defaults.persistentDomain(forName: f.suite)?.isEmpty ?? true)
    }

    func testCopySettingsDoesNotCommitTextOrDiscardAnUnappliedPreset() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        let display = DisplayChoice(id: UUID().uuidString, name: "副屏", frame: .zero)
        screen.owner.connectedDisplays = { [display] }
        let row = try XCTUnwrap(SettingsCategory.allCases.firstIndex(of: .projects))
        screen.categories.selectRowIndexes([row], byExtendingSelection: false)
        screen.ui.settle()
        let field = try XCTUnwrap(screen.ui.controls(NSTextField.self).first {
            $0.identifier?.rawValue == SettingsSearchStyle.customLimitID
        })
        field.selectText(nil)
        let draft = try XCTUnwrap(field.currentEditor() as? NSTextView)
        draft.insertText("42", replacementRange: NSRange(location: 0, length: draft.string.utf16.count))
        XCTAssertFalse(screen.owner.selectCopyDisplay(display.id))
        XCTAssertTrue(screen.window.firstResponder === draft)
        XCTAssertEqual(screen.categories.selectedRow, row)
        XCTAssertEqual(draft.string, "42")
        XCTAssertEqual(f.defaults.vsCodeRecentProjectLimit, 5)
        draft.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(f.defaults.vsCodeRecentProjectLimit, 42)

        _ = try screen.find("外观预设", at: "shelf-preset", page: .displays, in: f)
        try screen.ui.choose("暖纸")
        let before = f.defaults.persistentDomain(forName: f.suite) as NSDictionary?
        XCTAssertFalse(screen.owner.selectCopyDisplay(display.id))
        try screen.ui.click("取消")
        XCTAssertTrue(screen.owner.selectCopyDisplay(display.id))
        XCTAssertEqual(f.defaults.persistentDomain(forName: f.suite) as NSDictionary?, before)
    }

    func testCopyStatusSearchKeepsTheChosenScreenAndNeverEnablesIt() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let a = DisplayChoice(id: UUID().uuidString, name: "同名屏幕", frame: .zero)
        let b = DisplayChoice(id: UUID().uuidString, name: a.name, frame: NSRect(x: 0, y: 0, width: 960, height: 540))
        var displays = [a, b]
        DisplayPreferences(isEnabled: false).save(for: b.id, defaults: f.defaults)
        let before = f.defaults.persistentDomain(forName: f.suite) as NSDictionary?
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        screen.owner.connectedDisplays = { displays }
        _ = try screen.type("看不到副本")
        try screen.key("\u{1b}", 53)
        XCTAssertEqual(screen.categories.selectedRow, SettingsCategory.allCases.firstIndex(of: .general))
        let status = try screen.find("副本状态", at: "copy-status", page: .displays, in: f)
        XCTAssertNil(status.control)
        try screen.ui.choose(b.label(in: displays))
        let picker = try XCTUnwrap(SettingsSearchLocation(try XCTUnwrap(SettingsSearchIndex.item("screen")),
                                                         in: screen.content)?.control as? NSPopUpButton)
        _ = try screen.find("恢复此屏默认设置", at: "reset-display", page: .displays, in: f)
        _ = try screen.find("看不到副本", at: "copy-status", page: .displays, in: f)
        XCTAssertEqual(picker.titleOfSelectedItem, b.label(in: displays))
        XCTAssertFalse(picker.visibleRect.isEmpty)
        displays = [a]
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: NSApp)
        screen.ui.settle()
        _ = try screen.find("副本状态", at: "copy-status", page: .displays, in: f)
        XCTAssertEqual(picker.titleOfSelectedItem, DisplayPreferenceConstants.displayPickerTitle)
        XCTAssertEqual(f.defaults.persistentDomain(forName: f.suite) as NSDictionary?, before)
        screen.settings.privacy.presentationProtected = true
        XCTAssertNil(picker.window)
        XCTAssertFalse(screen.field.isEnabled)
    }

    func testShelfPresetMenuChangesOnlyTheSampleUntilApplied() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        let found = try screen.find("外观预设", at: "shelf-preset", page: .displays, in: f)
        let picker = try XCTUnwrap(found.control as? NSPopUpButton)
        let sample = try XCTUnwrap(screen.ui.controls(DockShelfView.self).first)
        let before = f.defaults.persistentDomain(forName: f.suite) as NSDictionary?
        func previewPaper() throws {
            let menu = try XCTUnwrap(picker.menu)
            menu.update()
            let index = try XCTUnwrap(menu.items.firstIndex { $0.title == "暖纸" })
            menu.performActionForItem(at: index)
            screen.ui.settle()
            XCTAssertEqual(sample.appearance?.name, .aqua)
            XCTAssertEqual(sample.state, .inactive)
            XCTAssertEqual(f.defaults.persistentDomain(forName: f.suite) as NSDictionary?, before)
        }
        try previewPaper()
        try screen.ui.click("取消")
        XCTAssertNil(sample.appearance)
        try previewPaper()
        try screen.ui.click("应用")
        XCTAssertEqual(DisplayShelf(DockStyle.load(defaults: f.defaults)), ShelfPreset.paper.shelf)
        try screen.ui.click("撤销")
        XCTAssertEqual(DockStyle.load(defaults: f.defaults), DockStyle())
        XCTAssertEqual(picker.title, "原样")
    }

    func testShelfPresetSearchDoesNotSelectScopeOrEnableCustomization() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        let a = DisplayChoice(id: UUID().uuidString, name: "Studio", frame: .zero)
        screen.owner.connectedDisplays = { [a] }
        let preset = try screen.find("外观预设", at: "shelf-preset", page: .displays, in: f)
        let picker = try XCTUnwrap(preset.control as? NSPopUpButton)
        XCTAssertTrue(screen.window.firstResponder === picker)
        let sample = try XCTUnwrap(screen.ui.controls(DockShelfView.self).first)
        XCTAssertTrue(sample.visibleRect.contains(sample.bounds))
        _ = try screen.find("恢复此屏默认设置", at: "reset-display", page: .displays, in: f)
        _ = try screen.find("外观预设", at: "shelf-preset", page: .displays, in: f)
        XCTAssertTrue(sample.visibleRect.contains(sample.bounds), "从页尾搜索也要看见试用效果")
        let local = try screen.find("本屏 外观预设", at: "shelf-scope", page: .displays, in: f)
        XCTAssertEqual((local.control as? NSSegmentedControl)?.selectedSegment, 0)
        try screen.key("\u{f703}", 124)
        try screen.key(" ", 49)
        let follow = try screen.find("本屏 外观预设", at: "display-shelf", page: .displays, in: f)
        XCTAssertEqual((follow.control as? NSSegmentedControl)?.selectedSegment, 0)
        XCTAssertNil(f.defaults.object(forKey: DisplayPreferenceConstants.keyPrefix + a.id))
        try screen.key("\u{f703}", 124)
        try screen.key(" ", 49)
        let result = try screen.find("本屏 暖纸", at: "display-shelf-preset", page: .displays, in: f)
        XCTAssertTrue(result.control is NSPopUpButton)
        XCTAssertTrue(screen.window.firstResponder === result.control)
        XCTAssertEqual(DisplayPreferences.load(for: a.id, defaults: f.defaults).shelf, DisplayShelf(DockStyle()))
    }

    func testIconMagnificationKeyboardSearchDoesNotEnableCustomOrChangeWindowPreviews() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        let display = DisplayChoice(id: UUID().uuidString, name: "Studio", frame: .zero)
        screen.owner.connectedDisplays = { [display] }
        func profile() -> DisplayPreferences { DisplayPreferences.load(for: display.id, defaults: f.defaults) }
        let previews = PreviewPreferences(defaults: f.defaults)
        XCTAssertEqual(SettingsSearchIndex.results(for: "悬停放大", in: .previews).map(\.key), ["magnify"])
        let start = try screen.find("放大倍数", at: "icon-magnification", page: .displays, in: f)
        let control = try XCTUnwrap(start.control as? NSSegmentedControl)
        XCTAssertEqual((0..<control.segmentCount).map { control.label(forSegment: $0) }, ["跟随系统", "关闭", "自定"])
        XCTAssertEqual(profile(), DisplayPreferences())
        try screen.key("\u{f703}", 124)
        try screen.key(" ", 49)
        XCTAssertEqual(profile().hoverMagnification, .off)
        let mode = try screen.find("图标悬停放大", at: "icon-magnification", page: .displays, in: f)
        XCTAssertTrue(mode.control === control)
        XCTAssertTrue(screen.window.firstResponder === control)
        try screen.key("\u{f703}", 124)
        try screen.key(" ", 49)
        let factor = try screen.find("放大倍数", at: "magnification-factor", page: .displays, in: f)
        XCTAssertTrue(factor.control is NSSlider)
        XCTAssertTrue(screen.window.firstResponder === factor.control)
        XCTAssertEqual(profile(), DisplayPreferences(hoverMagnification: .custom))
        try screen.key("\u{f703}", 124)
        XCTAssertEqual(profile().magnificationPercent, 140)
        try screen.key("\u{f702}", 123)
        XCTAssertEqual(profile().magnificationPercent, 135)
        let reopened = PreviewPreferences(defaults: f.defaults)
        XCTAssertEqual(reopened.magnify, previews.magnify)
        XCTAssertEqual(reopened.delay, previews.delay)
    }

    func testShelfSearchRespectsScopeModeAndScreenWithoutSelectingOrEnablingThem() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let a = DisplayChoice(id: UUID().uuidString, name: "Studio", frame: .zero)
        let b = DisplayChoice(id: UUID().uuidString, name: a.name, frame: a.frame)
        var displays = [a, b]
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        screen.owner.connectedDisplays = { displays }
        func search(_ query: String, _ key: String) throws -> NSSegmentedControl {
            let row = try screen.find(query, at: key, page: .displays, in: f)
            return try XCTUnwrap(row.control as? NSSegmentedControl)
        }
        func next() throws {
            try screen.key("\u{f703}", 124)
            try screen.key(" ", 49)
        }
        XCTAssertEqual(try search("本屏 底板边线", "shelf-scope").selectedSegment, 0)
        try next()
        XCTAssertEqual(try search("本屏主题", "display-shelf").selectedSegment, 0)
        let hint = try XCTUnwrap(screen.ui.controls(NSTextField.self).first {
            !$0.isHidden && $0.stringValue.contains("请先选择“本屏自定”")
        })
        try next()
        XCTAssertTrue(hint.isHidden)
        XCTAssertEqual(try search("全局 主题", "shelf-scope").selectedSegment, 1)
        XCTAssertEqual(try search("本屏 底板边线", "display-shelf-border").selectedSegment, 0)
        try next()
        XCTAssertEqual(try search("本屏自选颜色", "display-shelf-tint").selectedSegment, 0)
        try next()
        try next()
        let color = try screen.find("本屏 自选颜色", at: "display-tint-color", page: .displays, in: f)
        let well = try XCTUnwrap(color.control as? NSColorWell)
        XCTAssertTrue(screen.window.firstResponder === well)
        well.color = .red
        XCTAssertTrue(well.sendAction(well.action, to: well.target))
        screen.ui.settle()
        let before = f.defaults.persistentDomain(forName: f.suite) as NSDictionary?
        XCTAssertNil(f.defaults.object(forKey: DisplayPreferenceConstants.keyPrefix + b.id))
        XCTAssertNil(f.defaults.object(forKey: DockShelfBorder.key))
        XCTAssertNil(f.defaults.object(forKey: ShelfTintDefaults.key))
        displays = [b]
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: NSApp)
        screen.ui.settle()
        XCTAssertNil(well.window)
        _ = try screen.find("本屏 自选颜色", at: "screen", page: .displays, in: f)
        displays = [b, a]
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: NSApp)
        screen.ui.settle()
        well.color = .blue
        well.sendAction(well.action, to: well.target)
        XCTAssertEqual(try search("本屏 边线", "display-shelf-border").selectedSegment, 1)
        XCTAssertEqual(f.defaults.persistentDomain(forName: f.suite) as NSDictionary?, before)
    }

    func testKeyboardHidesOnlyUnpinnedRunningItemsOnTheSelectedDisplay() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        let a = DisplayChoice(id: UUID().uuidString, name: "工作屏", frame: NSRect(x: 0, y: 0, width: 1440, height: 900))
        let b = DisplayChoice(id: UUID().uuidString, name: a.name, frame: a.frame.offsetBy(dx: 1440, dy: 0))
        screen.owner.connectedDisplays = { [a, b] }
        let row = try screen.find("隐藏未固定", at: "running", page: .displays, in: f)
        let control = try XCTUnwrap(row.control as? NSSegmentedControl)
        XCTAssertTrue(screen.window.firstResponder === control)
        XCTAssertEqual(control.selectedSegment, 0)
        try screen.key("\u{f703}", 124)
        try screen.key("\u{f703}", 124)
        try screen.key(" ", 49)
        XCTAssertEqual(control.selectedSegment, 2)
        XCTAssertTrue(screen.window.firstResponder === control)
        XCTAssertEqual(DisplayPreferences.load(for: a.id, defaults: f.defaults), DisplayPreferences(runningItems: .hidden))
        XCTAssertEqual(DisplayPreferences.load(for: b.id, defaults: f.defaults), DisplayPreferences())
    }

    func testSystemDotSearchRequiresDotModeAndRemembersOnlyThisDisplay() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        let a = DisplayChoice(id: UUID().uuidString, name: "工作屏", frame: .zero)
        let b = DisplayChoice(id: UUID().uuidString, name: "副屏", frame: .zero)
        screen.owner.connectedDisplays = { [a, b] }
        let item = try XCTUnwrap(SettingsSearchIndex.results(for: "包括系统圆点").first)
        let parent = try screen.find(item.title, at: NotificationBadgeMode.searchKey, page: .displays, in: f)
        XCTAssertEqual((parent.control as? NSPopUpButton)?.titleOfSelectedItem, "数字")
        try screen.ui.choose("仅圆点")
        let row = try screen.find("系统圆点", at: item.key, page: .displays, in: f)
        let control = try XCTUnwrap(row.control as? NSSwitch)
        XCTAssertTrue(screen.window.firstResponder === control)
        XCTAssertEqual(control.state, .off)
        try screen.key(" ", 49)
        XCTAssertEqual(control.state, .on)
        for mode in ["隐藏", "数字"] {
            try screen.ui.choose(mode)
            XCTAssertNil(SettingsSearchLocation(item, in: screen.content))
            let target = try screen.find(item.title, at: NotificationBadgeMode.searchKey, page: .displays, in: f)
            XCTAssertEqual((target.control as? NSPopUpButton)?.titleOfSelectedItem, mode)
        }
        try screen.ui.choose("仅圆点")
        let restored = try screen.find("符号角标", at: item.key, page: .displays, in: f)
        XCTAssertEqual((restored.control as? NSSwitch)?.state, .on)
        XCTAssertEqual(DisplayPreferences.load(for: a.id, defaults: f.defaults),
                       DisplayPreferences(notificationBadge: .dot, includeSystemDots: true))
        XCTAssertNil(f.defaults.object(forKey: DisplayPreferenceConstants.keyPrefix + b.id))
        try screen.ui.click("恢复此屏默认设置")
        XCTAssertEqual(DisplayPreferences.load(for: a.id, defaults: f.defaults), DisplayPreferences())
    }

    func testDisconnectedDisplayPausesEditsAndSearchRevealsTheOnlinePicker() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let a = DisplayChoice(id: UUID().uuidString, name: "Studio Display",
                              frame: NSRect(x: 0, y: 0, width: 1920, height: 1080))
        let b = DisplayChoice(id: UUID().uuidString, name: a.name, frame: a.frame.offsetBy(dx: 1920, dy: 0))
        DisplayPreferences(tileSize: 40).save(for: a.id, defaults: f.defaults)
        DisplayPreferences(notificationBadge: .hidden).save(for: b.id, defaults: f.defaults)
        let before = f.defaults.persistentDomain(forName: f.suite) as NSDictionary?
        var displays = [a, b]
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        screen.owner.connectedDisplays = { displays }
        func refresh(_ next: [DisplayChoice]) {
            displays = next
            NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: NSApp)
            screen.ui.settle()
        }
        func location(_ key: String) throws -> SettingsSearchLocation {
            let item = try XCTUnwrap(SettingsSearchIndex.item(key))
            return try XCTUnwrap(SettingsSearchLocation(item, in: screen.content), key)
        }
        let badge = NotificationBadgeMode.searchKey
        _ = try screen.find("选择显示器", at: "screen", page: .displays, in: f)
        try screen.ui.choose(b.label(in: displays))
        let focused = try screen.find("通知角标", at: badge, page: .displays, in: f)
        let original = try XCTUnwrap(focused.control as? NSPopUpButton)
        XCTAssertTrue(screen.window.firstResponder === original)
        XCTAssertEqual(original.titleOfSelectedItem, "隐藏")
        refresh([b, a])
        XCTAssertTrue(screen.window.firstResponder === original)
        refresh([a])
        for key in [badge, "enabled", "position", "icon-size", "icon-spacing", "icon-magnification",
                    "magnification-factor", "running", "running-exclusions", RecentAppMode.searchKey, "reset-display"] {
            XCTAssertFalse(try location(key).enabled, key)
        }
        _ = try screen.find("最近应用", at: "screen", page: .displays, in: f)
        _ = try screen.find("图标间距", at: "screen", page: .displays, in: f)
        _ = try screen.find("放大倍数", at: "screen", page: .displays, in: f)
        XCTAssertTrue(try location("theme").enabled)
        let target = try screen.find("通知角标", at: "screen", page: .displays, in: f)
        let picker = try XCTUnwrap(target.control as? NSPopUpButton)
        XCTAssertTrue(screen.window.firstResponder === picker)
        XCTAssertTrue(picker.itemTitles.contains(a.label(in: displays)))
        let notice = try XCTUnwrap(screen.ui.controls(NSTextField.self).first {
            !$0.isHidden && $0.stringValue.contains("原屏幕已断开")
        })
        try capture(screen.content, "display-disconnected")
        refresh([])
        XCTAssertFalse(try screen.find("本屏工具集", at: "screen", page: .displays, in: f).enabled)
        refresh([b, a])
        XCTAssertTrue(notice.isHidden)
        XCTAssertNil(original.window)
        XCTAssertEqual((try location(badge).control as? NSPopUpButton)?.titleOfSelectedItem, "隐藏")
        XCTAssertEqual(f.defaults.persistentDomain(forName: f.suite) as NSDictionary?, before)
        try screen.ui.choose("仅圆点")
        XCTAssertEqual(DisplayPreferences.load(for: b.id, defaults: f.defaults).notificationBadge, .dot)
        let recent = try screen.find("最近应用", at: RecentAppMode.searchKey, page: .displays, in: f)
        let mode = try XCTUnwrap(recent.control as? NSSegmentedControl)
        XCTAssertTrue(screen.window.firstResponder === mode)
        XCTAssertEqual(mode.selectedSegment, 0)
        try screen.key("\u{f703}", 124)
        try screen.key(" ", 49)
        XCTAssertEqual(DisplayPreferences.load(for: b.id, defaults: f.defaults),
                       DisplayPreferences(recentApps: .hidden, notificationBadge: .dot))
        let keyA = DisplayPreferenceConstants.keyPrefix + a.id
        XCTAssertEqual(f.defaults.data(forKey: keyA), before?[keyA] as? Data)

        let spacing = try screen.find("宽松", at: "icon-spacing", page: .displays, in: f)
        let control = try XCTUnwrap(spacing.control as? NSSegmentedControl)
        XCTAssertTrue(screen.window.firstResponder === control)
        XCTAssertEqual(control.selectedSegment, 1)
        try screen.key("\u{f703}", 124)
        try screen.key(" ", 49)
        XCTAssertTrue(screen.window.firstResponder === control)
        XCTAssertEqual(DisplayPreferences.load(for: b.id, defaults: f.defaults).iconSpacing, .loose)
        XCTAssertEqual(f.defaults.data(forKey: keyA), before?[keyA] as? Data)

        refresh([a])
        _ = try screen.find("显示窗口预览", at: "general-previews", page: .general, in: f)
        _ = try screen.find("通知角标", at: "screen", page: .displays, in: f)
        try screen.ui.choose(a.label(in: displays))
        refresh([b, a])
        XCTAssertEqual((try location(badge).control as? NSPopUpButton)?.titleOfSelectedItem, "数字")
        XCTAssertEqual((try location("screen").control as? NSPopUpButton)?.titleOfSelectedItem, a.label(in: displays))
    }

    func testShelfBorderSearchAndKeyboardSelectionKeepThePreviewVisible() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        let controller = screen.settings.controller
        var increased = false
        controller.connectedScreens = { [] }
        controller.readIncreaseContrast = { increased }
        controller.observeDisplayPreferences()
        let target = try screen.find("底板边线", at: "shelf-border", page: .displays, in: f)
        let picker = try XCTUnwrap(target.control as? NSSegmentedControl)
        let sample = try XCTUnwrap(screen.ui.controls(DockShelfView.self).first)
        XCTAssertEqual((0..<picker.segmentCount).map { picker.label(forSegment: $0) }, ["原样", "无边线", "细边线", "清晰边线"])
        XCTAssertEqual(picker.selectedSegment, 0)
        let widths: [CGFloat] = [0, 1 / screen.window.backingScaleFactor, 1]
        for (index, value) in ["none", "thin", "prominent"].enumerated() {
            XCTAssertTrue(screen.window.firstResponder === picker)
            screen.window.sendEvent(try screen.event("\u{f703}", 124, flags: [.numericPad, .function]))
            try screen.key(" ", 49)
            XCTAssertEqual(picker.selectedSegment, index + 1)
            XCTAssertEqual(f.defaults.string(forKey: "dockShelfBorder"), value)
            XCTAssertEqual(sample.layer?.borderWidth, widths[index])
            XCTAssertTrue(screen.ui.controls(DockShelfView.self).first === sample)
            XCTAssertTrue(sample.visibleRect.contains(sample.bounds))
            if value == "none" {
                for enabled in [true, false] {
                    increased = enabled
                    NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
                                                              object: nil)
                    screen.ui.settle()
                    XCTAssertEqual(sample.layer?.borderWidth, enabled ? 1 : 0)
                    XCTAssertEqual(picker.selectedSegment, 1)
                    XCTAssertEqual(f.defaults.string(forKey: "dockShelfBorder"), "none")
                }
            }
        }
        XCTAssertTrue(try screen.find("提高对比度", at: "shelf-border", page: .displays, in: f).control === picker)
    }

    func testTintSearchFollowsTheModeWithoutEnablingIt() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        let target = try screen.find("底板着色", at: "shelf-tint", page: .displays, in: f)
        let picker = try XCTUnwrap(target.control as? NSSegmentedControl)
        let sample = try XCTUnwrap(screen.ui.controls(DockShelfView.self).first)
        let size = sample.bounds.size
        XCTAssertEqual((0..<picker.segmentCount).map { picker.label(forSegment: $0) }, ["无", "系统强调色", "自选颜色"])
        XCTAssertEqual(picker.selectedSegment, 0)
        for query in ["系统强调色", "自选颜色", "着色强度"] {
            let result = try screen.find(query, at: "shelf-tint", page: .displays, in: f)
            XCTAssertTrue(result.control === picker)
            XCTAssertTrue(screen.window.firstResponder === picker)
            XCTAssertEqual(picker.selectedSegment, 0)
        }
        func nextMode() throws {
            screen.window.sendEvent(try screen.event("\u{f703}", 124, flags: [.numericPad, .function]))
            try screen.key(" ", 49)
        }
        try nextMode()
        XCTAssertEqual(picker.selectedSegment, 1)
        let strength = try screen.find("着色强度", at: "tint-strength", page: .displays, in: f)
        XCTAssertTrue(strength.control is NSSlider)
        XCTAssertTrue(screen.window.firstResponder === strength.control)
        screen.window.sendEvent(try screen.event("\u{f703}", 124, flags: [.numericPad, .function]))
        screen.ui.settle()
        XCTAssertEqual(DockShelfTint.load(defaults: f.defaults).strength, 13)
        _ = try screen.find("自选颜色", at: "shelf-tint", page: .displays, in: f)
        XCTAssertEqual(picker.selectedSegment, 1)
        try nextMode()
        XCTAssertEqual(picker.selectedSegment, 2)
        let color = try screen.find("自选颜色", at: "tint-color", page: .displays, in: f)
        let well = try XCTUnwrap(color.control as? NSColorWell)
        XCTAssertTrue(screen.window.firstResponder === well)
        XCTAssertEqual(well.accessibilityLabel(), "自选颜色")
        let custom = DockShelfTint.SRGB(red: 221, green: 48, blue: 83)
        well.color = custom.color
        XCTAssertTrue(well.sendAction(well.action, to: well.target))
        screen.ui.settle()
        XCTAssertEqual(DockShelfTint.load(defaults: f.defaults), DockShelfTint(mode: .custom, strength: 13, custom: custom))
        XCTAssertTrue(screen.ui.controls(DockShelfView.self).first === sample)
        XCTAssertEqual(sample.bounds.size, size)
        screen.settings.privacy.presentationProtected = true
        XCTAssertNil(well.window)
        XCTAssertNil(sample.window)
        well.color = .black
        well.sendAction(well.action, to: well.target)
        XCTAssertEqual(DockShelfTint.load(defaults: f.defaults).custom, custom)
    }

    func testShelfMaterialSearchAndDisabledOpacityLeadToTheKeyboardPicker() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        DockAppearance(opacity: 0).save(defaults: f.defaults)
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        let target = try screen.find("底板材质", at: "shelf-material", page: .displays, in: f)
        let shelf = try XCTUnwrap(screen.ui.controls(DockShelfView.self).first)
        if NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
            XCTAssertFalse(target.enabled)
            XCTAssertEqual(shelf.alphaValue, 1)
            XCTAssertFalse(try screen.find("背景不透明度", at: "shelf-material", page: .displays, in: f).enabled)
            XCTAssertTrue(screen.ui.controls(NSTextField.self).contains { $0.stringValue == DockShelfMaterial.reducedHint })
            return
        }
        let picker = try XCTUnwrap(target.control as? NSSegmentedControl)
        XCTAssertEqual(picker.label(forSegment: 0), "半透明")
        XCTAssertEqual(picker.label(forSegment: 1), "实色")
        XCTAssertEqual(picker.selectedSegment, 0)
        XCTAssertTrue(screen.window.firstResponder === picker)
        XCTAssertEqual(shelf.alphaValue, 0)
        // 原生分段控件用方向键移焦，空格确认。
        func selectSegment(_ arrow: String, code: UInt16) throws {
            screen.window.sendEvent(try screen.event(arrow, code, flags: [.numericPad, .function]))
            try screen.key(" ", 49)
        }
        try selectSegment("\u{f703}", code: 124)
        XCTAssertEqual(picker.selectedSegment, 1)
        XCTAssertEqual(shelf.alphaValue, 1)
        let opacity = try screen.find("背景不透明度", at: "shelf-material", page: .displays, in: f)
        XCTAssertTrue(opacity.control === picker)
        XCTAssertTrue(screen.ui.controls(NSTextField.self).contains { $0.stringValue.contains("切回“半透明”") })
        _ = try screen.find("实色", at: "shelf-material", page: .displays, in: f)
        XCTAssertTrue(screen.window.firstResponder === picker)
        try selectSegment("\u{f702}", code: 123)
        XCTAssertEqual(picker.selectedSegment, 0)
        XCTAssertEqual(shelf.alphaValue, 0)
        XCTAssertTrue(try screen.find("背景不透明度", at: "opacity", page: .displays, in: f).enabled)
        XCTAssertFalse(screen.settings.controller.includePrimaryScreen)
    }

    func testAppearancePreviewIsVisibleWithoutCopiesAndBackgroundIsOnlyASample() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        screen.window.appearance = NSAppearance(named: .aqua)
        screen.categories.selectRowIndexes([try XCTUnwrap(SettingsCategory.allCases.firstIndex(of: .displays))],
                                            byExtendingSelection: false)
        screen.ui.settle()
        let shelf = try XCTUnwrap(screen.ui.controls(DockShelfView.self).first)
        XCTAssertFalse(shelf.bounds.isEmpty)
        XCTAssertTrue(shelf.visibleRect.contains(shelf.bounds))
        XCTAssertEqual(shelf.blendingMode, .withinWindow)
        XCTAssertTrue(screen.ui.controls(IconsView.self).isEmpty)
        let background = try XCTUnwrap(screen.ui.controls(NSSegmentedControl.self).first {
            $0.label(forSegment: 0) == "浅色背景"
        })
        XCTAssertEqual(background.label(forSegment: 1), "深色背景")
        XCTAssertEqual(background.selectedSegment, 0)
        let before = f.defaults.persistentDomain(forName: f.suite) as NSDictionary?
        XCTAssertTrue(screen.window.makeFirstResponder(background))
        background.selectedSegment = 1
        XCTAssertTrue(background.sendAction(background.action, to: background.target))
        screen.ui.settle()
        XCTAssertTrue(screen.window.firstResponder === background)
        XCTAssertEqual(background.selectedSegment, 1)
        XCTAssertTrue(screen.ui.controls(DockShelfView.self).first === shelf)
        XCTAssertEqual(f.defaults.persistentDomain(forName: f.suite) as NSDictionary?, before)
        XCTAssertFalse(screen.settings.controller.includePrimaryScreen)
        for (query, key) in [("外观预览", "appearance-preview"), ("主题", "theme"),
                             ("背景不透明度", "opacity"), ("圆角", "radius"),
                             ("强调色短线", "active-mark"), ("显示窗口数量", "counts")] {
            _ = try screen.find(query, at: key, page: .displays, in: f)
        }
        screen.settings.privacy.presentationProtected = true
        XCTAssertNil(background.window)
        XCTAssertNil(shelf.window)
    }

    func testProjectNewWindowSearchFocusesThePrerequisiteThenTheLocalSwitch() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        let master = try screen.find("VS Code 新窗口", at: "quick-pick", page: .projects, in: f)
        XCTAssertTrue(screen.window.firstResponder === master.control)
        XCTAssertEqual((master.control as? NSButton)?.state, .off)
        XCTAssertNil(f.defaults.object(forKey: "projectQuickPickNewWindow"))
        try screen.key(" ", 49)
        let row = try screen.find("⌘↩", at: "quick-new-window", page: .projects, in: f)
        let toggle = try XCTUnwrap(row.control as? NSSwitch)
        XCTAssertTrue(screen.window.firstResponder === toggle)
        XCTAssertEqual(toggle.state, .on)
        XCTAssertTrue(toggle.accessibilityLabel()?.contains("在新窗口打开") == true)
        XCTAssertTrue(toggle.accessibilityHelp()?.contains("本地文件夹") == true)
        try screen.key(" ", 49)
        XCTAssertEqual(f.defaults.object(forKey: "projectQuickPickNewWindow") as? Bool, false)
        XCTAssertTrue(f.defaults.bool(forKey: "projectQuickPickEnabled"))
        XCTAssertNil(f.defaults.object(forKey: "projectQuickPickNameOnly"))
    }

    func testZoomRefreshSearchFollowsPrerequisitesAndChangesOnlyTheLocalControls() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        let magnify = try screen.find("动态预览", at: "magnify", page: .previews, in: f)
        XCTAssertEqual((magnify.control as? NSSwitch)?.state, .off)
        try screen.key(" ", 49)
        let refresh = try screen.find("刷新频率", at: "zoom-refresh", page: .previews, in: f)
        XCTAssertEqual((refresh.control as? NSSwitch)?.state, .off)
        XCTAssertTrue(screen.window.firstResponder === refresh.control)
        try screen.key(" ", 49)
        let row = try screen.find("每秒两次", at: "zoom-rate", page: .previews, in: f)
        let rate = try XCTUnwrap(row.control as? NSSegmentedControl)
        XCTAssertTrue(screen.window.firstResponder === rate)
        XCTAssertEqual(rate.selectedSegment, 0)
        XCTAssertEqual(rate.label(forSegment: 0), "1 次/秒")
        XCTAssertEqual(rate.label(forSegment: 1), "2 次/秒")
        rate.selectedSegment = 1
        XCTAssertTrue(rate.sendAction(rate.action, to: rate.target))
        screen.ui.settle()
        XCTAssertEqual(f.defaults.integer(forKey: "windowPreviewZoomRefreshRate"), 2)
        XCTAssertTrue(f.defaults.bool(forKey: "windowPreviewRefreshZoom"))
        screen.settings.previews.enabled = false
        screen.ui.settle()
        let master = try screen.find("刷新频率", at: "previews", page: .previews, in: f)
        XCTAssertEqual((master.control as? NSSwitch)?.state, .off)
    }

    func testMinimizedLastSearchFocusAndToggleWithoutChangingTheBaseSort() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        f.defaults.set("title", forKey: PreviewDefaults.sort)
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        let row = try screen.find("最小化 置后", at: "minimized-last", page: .previews, in: f)
        let toggle = try XCTUnwrap(row.control as? NSSwitch)
        XCTAssertTrue(screen.window.firstResponder === toggle)
        XCTAssertEqual(toggle.state, .off)
        try capture(screen.content, "preview-minimized-last")
        screen.settings.previews.onHoverInvalidation = { XCTFail("切换顺序不应收起当前预览") }
        screen.settings.previews.onPanelInvalidation = { XCTFail("切换顺序不应打断选窗") }
        try screen.key(" ", 49)
        XCTAssertEqual(toggle.state, .on)
        XCTAssertTrue(screen.settings.previews.minimizedLast)
        XCTAssertEqual(screen.settings.previews.sort, .title)
        try screen.key(" ", 49)
        XCTAssertFalse(PreviewPreferences(defaults: f.defaults).minimizedLast)
    }

    func testCrossDisplaySearchKeepsExistingClickPreferenceWhenActionsAreHidden() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        f.defaults.set(true, forKey: "windowPreviewOriginalFirst")
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        let result = try screen.find("显示跨屏窗口动作", at: "cross-display-actions", page: .previews, in: f)
        let toggle = try XCTUnwrap(result.control as? NSSwitch)
        XCTAssertEqual(toggle.state, .on)
        XCTAssertTrue(screen.window.firstResponder === toggle)
        try screen.key(" ", 49)
        XCTAssertFalse(screen.settings.previews.showCrossDisplayActions)
        let old = try screen.find("优先在原屏激活", at: "original", page: .previews, in: f)
        let choice = try XCTUnwrap(old.control as? NSSegmentedControl)
        XCTAssertEqual(choice.selectedSegment, 1)
        XCTAssertTrue(screen.window.firstResponder === choice)
        XCTAssertEqual(SettingsSearchIndex.results(for: "单击默认动作").first?.key, "original")
    }

    func testPairRatioSearchRespectsBothPrerequisitesAndFocusesTheNativePicker() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        let parent = try screen.find("三分之二", at: "pair", page: .previews, in: f)
        XCTAssertEqual((parent.control as? NSSwitch)?.state, .off)
        try screen.key(" ", 49)
        let row = try screen.find("2:1", at: "pair-ratio", page: .previews, in: f)
        let ratio = try XCTUnwrap(row.control as? NSSegmentedControl)
        XCTAssertTrue(screen.window.firstResponder === ratio)
        XCTAssertEqual(ratio.label(forSegment: 0), "各占一半")
        XCTAssertEqual(ratio.label(forSegment: 1), "当前窗口占约 ⅔")
        XCTAssertEqual(ratio.selectedSegment, 0)
        ratio.selectedSegment = 1
        XCTAssertTrue(ratio.sendAction(ratio.action, to: ratio.target))
        screen.ui.settle()
        XCTAssertEqual(PreviewPreferences(defaults: f.defaults).pairRatio, .currentTwoThirds)
        let master = try XCTUnwrap(SettingsSearchIndex.item("previews"))
        let toggle = try XCTUnwrap(SettingsSearchLocation(master, in: screen.content)?.control as? NSSwitch)
        XCTAssertTrue(screen.window.makeFirstResponder(toggle))
        try screen.key(" ", 49)
        let off = try screen.find("各占一半", at: "previews", page: .previews, in: f)
        XCTAssertEqual((off.control as? NSSwitch)?.state, .off)
    }

    func testPreviewScopeSearchFindsTheLiveControlAndRestoresItsSelection() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        for (query, selected) in [("仅本屏", 0), ("范围", 1)] {
            let screen = try SearchSettingsUI(try XCTUnwrap(UserDefaults(suiteName: f.suite)))
            defer { screen.close() }
            let row = try screen.find(query, at: "preview-scope", page: .previews, in: f)
            let picker = try XCTUnwrap(row.control as? NSSegmentedControl)
            XCTAssertEqual(picker.label(forSegment: 0), "全部屏幕")
            XCTAssertEqual(picker.label(forSegment: 1), "仅本屏")
            XCTAssertEqual(picker.selectedSegment, selected)
            XCTAssertTrue(screen.window.makeFirstResponder(picker))
            picker.selectedSegment = 1 - selected
            XCTAssertTrue(picker.sendAction(picker.action, to: picker.target))
            screen.ui.settle()
            XCTAssertEqual(screen.settings.previews.scope, selected == 0 ? .local : .all)
            try capture(screen.content, "preview-scope-\(screen.settings.previews.scope.rawValue)")
        }
        XCTAssertEqual(PreviewPreferences(defaults: f.defaults).scope, .all)
        f.defaults.set(false, forKey: PreviewDefaults.enabled)
        let disabled = try SearchSettingsUI(f.defaults)
        defer { disabled.close() }
        let prerequisite = try disabled.find("全部屏幕", at: "previews", page: .previews, in: f)
        XCTAssertEqual((prerequisite.control as? NSSwitch)?.state, .off)
    }

    func testReturnGoesToTheCorrectDelayAndPersistsOnlyExplicitMenuActions() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        f.defaults.set(true, forKey: FolderPreviewDefaults.enabled)
        for reopen in [false, true] {
            let screen = try SearchSettingsUI(try XCTUnwrap(UserDefaults(suiteName: f.suite)))
            defer { screen.close() }
            XCTAssertEqual(screen.scope.selectedSegment, 0)
            XCTAssertEqual(screen.field.accessibilityLabel(), "搜索设置")
            XCTAssertNil(screen.field.recentsAutosaveName)
            XCTAssertEqual(screen.field.maximumRecents, 0)
            for (index, key, value) in [(0, "preview-delay", 0.5), (1, "folder-delay", 0.8)] {
                let before = f.defaults.persistentDomain(forName: f.suite)
                let table = try screen.type("显示延迟")
                XCTAssertEqual(table.numberOfRows, 2)
                let cell = try XCTUnwrap(table.view(atColumn: 0, row: index, makeIfNecessary: true))
                XCTAssertEqual(cell.accessibilityLabel(), index == 0 ? "显示延迟，窗口预览" : "显示延迟，文件与暂存 › 文件夹")
                try screen.key("\u{f701}", 125)
                XCTAssertEqual(table.selectedRow, 1)
                if index == 0 { try screen.key("\u{f700}", 126) }
                XCTAssertEqual(table.selectedRow, index)
                try screen.key("\r", 36)
                let location = try screen.target(key)
                let picker = try XCTUnwrap(location.control as? NSPopUpButton)
                let title = "\(value.formatted()) 秒"
                XCTAssertTrue(picker.isEnabled)
                XCTAssertEqual(screen.field.stringValue, "")
                XCTAssertTrue(screen.field.recentSearches.isEmpty)
                XCTAssertEqual(before as NSDictionary?, f.defaults.persistentDomain(forName: f.suite) as NSDictionary?)
                let menu = try XCTUnwrap(picker.menu)
                menu.update()
                if !reopen {
                    let choice = try XCTUnwrap(menu.item(withTitle: title))
                    menu.performActionForItem(at: menu.index(of: choice))
                    screen.ui.settle()
                }
                XCTAssertEqual(picker.titleOfSelectedItem, title)
            }
            XCTAssertEqual(screen.settings.previews.delay, 0.5)
            XCTAssertEqual(screen.settings.folders.delay, 0.8)
        }
    }

    func testScopeEmptyEscDisabledParentAndNewFeatureSearch() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        let table = try screen.type("显示延迟")
        screen.scope.selectedSegment = 1
        XCTAssertTrue(screen.scope.sendAction(screen.scope.action, to: screen.scope.target))
        screen.ui.settle()
        XCTAssertEqual(table.numberOfRows, 0)
        XCTAssertTrue(screen.ui.controls(NSTextField.self).contains { !$0.isHidden && $0.stringValue == "没有匹配的设置" })
        try screen.key("\r", 36)
        XCTAssertEqual(screen.categories.selectedRow, 0)
        try screen.key("\u{1b}", 53)
        XCTAssertEqual(screen.field.stringValue, "")
        XCTAssertTrue(screen.window.firstResponder === screen.categories)
        screen.scope.selectedSegment = 0
        try screen.type("文件夹  延迟")
        try screen.key("\r", 36)
        let enabled = try XCTUnwrap(screen.target("folders").control as? NSSwitch)
        XCTAssertEqual(enabled.state, .off)
        XCTAssertTrue(screen.ui.controls(NSTextField.self).contains { $0.stringValue.contains("请先开启“悬停时浏览文件夹”") })
        XCTAssertNil(f.defaults.object(forKey: FolderPreviewDefaults.enabled))
        try screen.type("窗口搜索 位置示意")
        try screen.key("\r", 36)
        _ = try screen.target("window-search")
        XCTAssertFalse(f.defaults.windowSearchEnabled)
        try screen.type("前台应用标记")
        try screen.key("\r", 36)
        _ = try screen.target("active-mark")
        XCTAssertTrue(f.defaults.persistentDomain(forName: f.suite)?.isEmpty ?? true)
    }

    func testClickInPageAndStaticHighlightExpiresWithAnimationsDisabled() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        screen.window.animationBehavior = .none
        NSAnimationContext.beginGrouping()
        defer { NSAnimationContext.endGrouping() }
        NSAnimationContext.current.duration = 0
        NSAnimationContext.current.allowsImplicitAnimation = false
        try screen.type("预览 显示延迟")
        try screen.key("\r", 36)
        let first = try screen.target("preview-delay")
        let table = try screen.type("显示延迟")
        XCTAssertFalse(first.row.subviews.contains { $0.identifier?.rawValue == SettingsSearchStyle.prefix + "highlight" })
        screen.scope.selectedSegment = 1
        XCTAssertTrue(screen.scope.sendAction(screen.scope.action, to: screen.scope.target))
        screen.ui.settle()
        XCTAssertEqual(table.numberOfRows, 1)
        XCTAssertTrue(table.sendAction(table.action, to: table.target))
        screen.ui.settle()
        let location = try screen.target("preview-delay")
        let highlight = try XCTUnwrap(location.row.subviews.first {
            $0.identifier?.rawValue == SettingsSearchStyle.prefix + "highlight"
        })
        XCTAssertTrue(highlight.layer?.animationKeys()?.isEmpty ?? true)
        let end = Date().addingTimeInterval(SettingsSearchStyle.highlightTime + 1)
        while highlight.superview != nil && Date() < end { screen.ui.settle() }
        XCTAssertNil(highlight.superview)
        XCTAssertTrue(f.defaults.persistentDomain(forName: f.suite)?.isEmpty ?? true)
    }
}

extension SettingsSidebarSearchTests {
    func testMarkedChineseReturnAndImmediateProtectionClear() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        let table = try screen.type("窗口")
        XCTAssertGreaterThan(table.numberOfRows, 1)
        let editor = try XCTUnwrap(screen.field.currentEditor() as? NSTextView)
        editor.setMarkedText("预览", selectedRange: NSRange(location: 2, length: 0),
                             replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(editor.hasMarkedText())
        let delegate = try XCTUnwrap(screen.field.delegate)
        for selector in [#selector(NSResponder.insertNewline(_:)), #selector(NSResponder.moveDown(_:)),
                         #selector(NSResponder.cancelOperation(_:))] {
            XCTAssertEqual(delegate.control?(screen.field, textView: editor, doCommandBy: selector), false)
        }
        XCTAssertTrue(screen.window.firstResponder === editor)
        XCTAssertEqual(screen.categories.selectedRow, 0)
        XCTAssertEqual(table.selectedRow, 0)
        screen.settings.privacy.presentationProtected = true
        // No run loop turn: neither marked text nor a selectable result may survive.
        XCTAssertTrue(screen.field.stringValue.isEmpty)
        XCTAssertTrue(editor.string.isEmpty)
        XCTAssertFalse(editor.hasMarkedText())
        XCTAssertFalse(screen.field.isEnabled)
        XCTAssertFalse(screen.scope.isEnabled)
        XCTAssertTrue(screen.field.recentSearches.isEmpty)
        XCTAssertEqual(table.numberOfRows, 0)
        XCTAssertNil(table.window)
        XCTAssertEqual(screen.categories.selectedRow, SettingsCategory.allCases.firstIndex(of: .privacy))
        _ = try screen.window.performKeyEquivalent(with: screen.event("f", 3, flags: .command))
        XCTAssertNil(screen.field.currentEditor())
        screen.settings.privacy.presentationProtected = false
        screen.ui.settle()
        XCTAssertTrue(screen.field.isEnabled)
        XCTAssertTrue(screen.field.stringValue.isEmpty)
        XCTAssertTrue(screen.field.recentSearches.isEmpty)
        XCTAssertFalse(screen.window.undoManager?.canUndo == true)
        // Leaving protection does not grant the search UI permission to open hidden lists.
        try screen.type("排除屏幕")
        try screen.key("\r", 36)
        let reveal = try XCTUnwrap(screen.target("privacy-lists").control as? NSButton)
        XCTAssertEqual(reveal.title, "查看应用和显示器限制")
        XCTAssertTrue(screen.ui.controls(NSTextField.self).contains { $0.stringValue.contains("名单尚未展开") })
        XCTAssertNil(SettingsSearchLocation(try XCTUnwrap(SettingsSearchIndex.item("exclude-screen")), in: screen.content))
        let sensitive = "/Users/Example/设计稿  私人文件夹"
        XCTAssertEqual(try screen.type(sensitive).numberOfRows, 0)
        screen.settings.privacy.presentationProtected = true
        XCTAssertEqual(screen.field.stringValue, "")
        XCTAssertFalse(screen.ui.controls(NSTextField.self).contains { $0.stringValue.contains(sensitive) })
        XCTAssertFalse(String(describing: f.defaults.persistentDomain(forName: f.suite)).contains(sensitive))
    }

    func testProtectionAfterMovingFocusToTheResultTable() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        let table = try screen.type("窗口预览")
        let editor = try XCTUnwrap(screen.field.currentEditor() as? NSTextView)
        XCTAssertTrue(screen.window.makeFirstResponder(table))
        XCTAssertNil(screen.field.currentEditor())
        XCTAssertNotEqual(screen.field.stringValue, "")
        screen.settings.privacy.presentationProtected = true
        XCTAssertTrue(screen.field.stringValue.isEmpty)
        XCTAssertTrue(editor.string.isEmpty)
        XCTAssertNil(table.window)
        XCTAssertTrue(screen.field.recentSearches.isEmpty)
    }

    func testRecordingAndImportPreviewRetainTheirKeys() throws {
        let f = ShortcutFixture()
        let source = ShortcutFixture()
        defer { f.cleanUp(); source.cleanUp() }
        source.defaults.set("list", forKey: PreviewDefaults.mode)
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(".build/\(source.suite).json")
        try SettingsArchive(defaults: source.defaults).writeNew(file)
        defer { try? FileManager.default.removeItem(at: file) }
        var accept: ((URL?) -> Void)?
        let screen = try SearchSettingsUI(f.defaults) { _, _, finish in accept = finish }
        defer { screen.close() }
        let display = DisplayChoice(id: UUID().uuidString, name: "副屏", frame: .zero)
        screen.owner.connectedDisplays = { [display] }
        try screen.type("导入预览")
        try screen.key("\r", 36)
        _ = try screen.target("import")
        try screen.ui.click("导入预览…")
        XCTAssertFalse(screen.field.isEnabled)
        XCTAssertFalse(screen.owner.selectCopyDisplay(display.id))
        try XCTUnwrap(accept)(file)
        let end = Date().addingTimeInterval(3)
        while !screen.ui.controls(NSButton.self).contains(where: { $0.title == "应用 0 项" }) && Date() < end {
            screen.ui.settle()
        }
        _ = try screen.window.performKeyEquivalent(with: screen.event("f", 3, flags: .command))
        XCTAssertNil(screen.field.currentEditor())
        XCTAssertFalse(screen.field.isEnabled)
        XCTAssertTrue(screen.ui.controls(NSButton.self).contains { $0.title == "应用 0 项" })
        XCTAssertFalse(screen.owner.selectCopyDisplay(display.id))
        try screen.ui.click("取消")
        XCTAssertTrue(screen.field.isEnabled)
        XCTAssertNil(f.defaults.object(forKey: PreviewDefaults.mode))

        try screen.type("显示或隐藏副本")
        try screen.key("\r", 36)
        let record = try XCTUnwrap(screen.target("copies-shortcut").control as? ShortcutRecordButton)
        record.performClick(nil)
        XCTAssertFalse(screen.owner.selectCopyDisplay(display.id))
        XCTAssertEqual(screen.settings.system.shortcuts.recording, .toggleCopies)
        XCTAssertFalse(screen.field.isEnabled)
        _ = try screen.window.performKeyEquivalent(with: screen.event("f", 3, flags: .command))
        XCTAssertNil(screen.field.currentEditor())
        // ⌘F belongs to recording here. One modifier is invalid, never a registration.
        XCTAssertNil(f.defaults.object(forKey: ShortcutAction.toggleCopies.rawValue))
        if screen.settings.system.shortcuts.recording != nil { try screen.key("\u{1b}", 53) }
        XCTAssertTrue(screen.field.isEnabled)
        try screen.type("设置搜索")
        try screen.key("\r", 36)
        XCTAssertNotNil(screen.field.currentEditor())
        XCTAssertTrue(screen.field.stringValue.isEmpty)
    }
}

extension SettingsSidebarSearchTests {
    func testLongResultsAndStableLayoutAcrossSizesAndAppearances() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        for size in [SettingsWindowLayout.size, SettingsWindowLayout.minimumSize] {
            screen.window.setContentSize(size)
            for dark in [false, true] {
                screen.window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                screen.ui.settle()
                let suffix = "\(Int(size.width))x\(Int(size.height))-" + (dark ? "dark" : "light")
                let field = screen.field.convert(screen.field.bounds, to: screen.content)
                let table = try screen.type("副本")
                let cell = try XCTUnwrap(table.view(atColumn: 0, row: 0, makeIfNecessary: true) as? NSTableCellView)
                XCTAssertEqual(cell.textField?.stringValue, GeneralPreference.includePrimaryScreen.title)
                XCTAssertEqual(cell.toolTip, cell.accessibilityLabel())
                XCTAssertEqual(cell.textField?.lineBreakMode, .byTruncatingTail)
                XCTAssertGreaterThan(cell.bounds.width, 120)
                XCTAssertLessThanOrEqual(cell.convert(cell.bounds, to: screen.content).maxX, SettingsWindowLayout.sidebarWidth)
                XCTAssertGreaterThan(table.numberOfRows, 8)
                try capture(screen.content, "long-" + suffix)
                try screen.type("显示延迟")
                try screen.key("\u{f701}", 125)
                try capture(screen.content, "delays-" + suffix)
                try screen.key("\r", 36)
                _ = try screen.target("folders")
                XCTAssertEqual(screen.content.bounds.size, size)
                XCTAssertEqual(screen.field.convert(screen.field.bounds, to: screen.content), field)
                try capture(screen.content, "dependency-" + suffix)
                let selected = try XCTUnwrap(screen.categories.view(atColumn: 0, row: screen.categories.selectedRow,
                                                                    makeIfNecessary: true) as? NSTableCellView)
                XCTAssertGreaterThanOrEqual(selected.bounds.width, try XCTUnwrap(selected.textField).intrinsicContentSize.width
                    + SettingsWindowLayout.iconSize + SettingsWindowLayout.iconGap)
                try screen.type("预览 显示延迟")
                try screen.key("\r", 36)
                _ = try screen.target("preview-delay")
                try capture(screen.content, "target-" + suffix)
            }
        }
    }

    private func capture(_ view: NSView, _ name: String) throws {
        guard ProcessInfo.processInfo.environment["DOCKECHO_RENDER_SETTINGS_SEARCH"] == "1" else { return }
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(".build/c1/evidence")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try png.write(to: folder.appendingPathComponent(name + ".png"))
    }
}

extension SettingsSidebarSearchTests {
    func testClickChoiceSearchAndKeyboardRespectThePreviewSwitch() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let key = "chooseWindowOnClick"
        let title = "有多个窗口时先选"
        XCTAssertEqual(SettingsSearchIndex.results(for: "单击 选窗口").first?.key, key)
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        let result = try screen.find(title, at: key, page: .mouse, in: f)
        let toggle = try XCTUnwrap(result.control as? NSSwitch)
        XCTAssertEqual(toggle.state, .off)
        XCTAssertEqual(toggle.accessibilityLabel(), title)
        XCTAssertNil(f.defaults.object(forKey: key))
        XCTAssertTrue(screen.window.firstResponder === toggle)
        try screen.key(" ", 49)
        XCTAssertEqual(toggle.state, .on)
        XCTAssertEqual(f.defaults.object(forKey: key) as? Bool, true)
        try capture(screen.content, "choose-window")
        screen.settings.previews.enabled = false
        screen.ui.settle()
        let parent = try screen.find(title, at: "previews", page: .previews, in: f)
        XCTAssertEqual((parent.control as? NSSwitch)?.state, .off)
        XCTAssertTrue(f.defaults.bool(forKey: key))
    }

    func testPinShortcutFindsItsDependencyThenBothRecordedControls() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        let keys = screen.settings.system.shortcuts
        let query = "固定窗口快捷键"
        let target = "window-pin-shortcut"
        let off = try screen.find(query, at: "pins", page: .previews, in: f)
        XCTAssertEqual((off.control as? NSSwitch)?.state, .off)
        XCTAssertFalse(f.defaults.windowPinsEnabled)
        f.defaults.set(true, forKey: WindowPinDefaults.enabled)
        screen.ui.settle()
        let available = try screen.find(query, at: target, page: .system, in: f)
        let button = try XCTUnwrap(available.control as? ShortcutRecordButton)
        XCTAssertEqual(button.command, .openWindowPins)
        XCTAssertNil(keys.recording)
        XCTAssertNil(keys.choices[.openWindowPins])
        button.performClick(nil)
        keys.finishRecording(f.first)
        screen.ui.settle()
        let saved = try screen.find(query, at: target, page: .system, in: f)
        let toggle = try XCTUnwrap(saved.control as? NSSwitch)
        let recorder = try XCTUnwrap(screen.ui.controls(ShortcutRecordButton.self).first { $0.command == .openWindowPins })
        XCTAssertEqual(toggle.state, .on)
        XCTAssertTrue(saved.row.bounds.contains(recorder.convert(recorder.bounds, to: saved.row)))
        try capture(screen.content, "recorded-pin")
        f.defaults.set(false, forKey: WindowPinDefaults.enabled)
        screen.ui.settle()
        _ = try screen.find(query, at: "pins", page: .previews, in: f)
        XCTAssertFalse(f.defaults.windowPinsEnabled)
        XCTAssertEqual(keys.choices[.openWindowPins]?.key, f.first)
    }

    func testLaunchGroupSearchFollowsDependenciesWithoutOpeningOrChangingGroups() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        let groups = screen.settings.controller.panels.launchGroups
        let entry = "launch-group-dock-entry"
        let query = "点击时显示"
        _ = try screen.find(query, at: "launch-groups", page: .projects, in: f)
        XCTAssertFalse(f.defaults.launchGroupDockAvailable)
        f.defaults.set(true, forKey: LaunchGroupDefaults.enabledKey)
        screen.ui.settle()
        _ = try screen.find("添加资源", at: "new-group", page: .projects, in: f)
        XCTAssertTrue(groups.groups.isEmpty)
        let dependency = try screen.find(query, at: entry, page: .projects, in: f)
        XCTAssertEqual((dependency.control as? NSSwitch)?.state, .off)
        groups.create()
        let first = try XCTUnwrap(groups.selected?.id)
        XCTAssertTrue(groups.rename(first, to: String(repeating: "联调与发布计划", count: 6) + "终稿"))
        groups.create()
        let current = try XCTUnwrap(groups.selected?.id)
        f.defaults.set(first.uuidString, forKey: LaunchGroupDock.targetKey)
        f.defaults.set(true, forKey: LaunchGroupDock.enabledKey)
        screen.window.appearance = NSAppearance(named: .darkAqua)
        screen.ui.settle()
        let enabled = try screen.find("启动组图标", at: entry, page: .projects, in: f)
        XCTAssertEqual((enabled.control as? NSSwitch)?.state, .on)
        let choice = try screen.find(query, at: "launch-group-choice", page: .projects, in: f)
        XCTAssertTrue((choice.control as? NSPopUpButton)?.title.hasPrefix("指定：") == true)
        try capture(screen.content, "group-choice")
        let picker = try screen.find("当前启动组", at: "current-group", page: .projects, in: f)
        XCTAssertEqual((picker.control as? NSPopUpButton)?.title, groups.selected?.name)
        let name = try screen.find("重命名启动组", at: "group-name", page: .projects, in: f)
        XCTAssertEqual((name.control as? NSTextField)?.stringValue, groups.selected?.name)
        let resources = try screen.find("添加资源", at: "group-resources", page: .projects, in: f)
        XCTAssertTrue((resources.control as? NSPopUpButton)?.pullsDown == true)
        XCTAssertEqual(groups.selected?.id, current)
        XCTAssertEqual(f.defaults.string(forKey: LaunchGroupDock.targetKey), first.uuidString)
    }
}

private extension SearchSettingsUI {
    func find(_ query: String, at key: String, page: SettingsCategory, in fixture: ShortcutFixture) throws -> SettingsSearchLocation {
        let defaults = settings.controller.defaults
        let before = defaults.persistentDomain(forName: fixture.suite) as NSDictionary?
        let table = try type(query)
        XCTAssertGreaterThan(table.numberOfRows, 0)
        try self.key("\r", 36)
        XCTAssertEqual(categories.selectedRow, SettingsCategory.allCases.firstIndex(of: page), query)
        XCTAssertEqual(defaults.persistentDomain(forName: fixture.suite) as NSDictionary?, before, query)
        return try target(key)
    }
}

extension SettingsSidebarSearchTests {
    func testEachDirectionalMoveSearchFindsItsOwnRecorderWithoutChangingTarget() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        f.defaults.set("pointer", forKey: FocusedWindowMoveDefaults.target)
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        let keys = screen.settings.system.shortcuts
        for (index, names) in [("向左", "left"), ("向右", "right"), ("向上", "up"), ("向下", "down")].enumerated() {
            let key = "focused-window-\(names.1)-shortcut"
            let result = try screen.find(names.0 + "移窗", at: key, page: .system, in: f)
            let button = try XCTUnwrap(result.control as? ShortcutRecordButton)
            XCTAssertTrue(screen.window.firstResponder === button)
            XCTAssertTrue(button.accessibilityLabel()?.contains(names.0) == true)
            XCTAssertNil(keys.choices[button.command])
            try screen.key(" ", 49)
            let chord = try screen.event(["a", "s", "d", "f"][index], UInt16(index), flags: [.control, .shift])
            XCTAssertTrue(screen.window.performKeyEquivalent(with: chord))
            screen.ui.settle()
            let saved = try screen.find("move window " + names.1, at: key, page: .system, in: f)
            XCTAssertEqual((saved.control as? NSSwitch)?.state, .on)
            XCTAssertEqual(keys.choices[button.command]?.key.code, UInt16(index))
        }
        XCTAssertEqual(keys.choices.count, 4)
        XCTAssertNil(keys.choices[.moveFocusedWindow])
        XCTAssertEqual(f.defaults.focusedWindowTarget, .pointer)
    }

    func testSameScreenCycleSearchFocusAndRecord() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        let key = "same-screen-cycle-shortcut"
        let result = try screen.find("本屏同应用下一窗", at: key, page: .system, in: f)
        let button = try XCTUnwrap(result.control as? ShortcutRecordButton)
        XCTAssertTrue(screen.window.firstResponder === button)
        XCTAssertEqual(button.accessibilityLabel(), "本屏同应用下一窗：录制…")
        XCTAssertTrue(button.accessibilityHelp()?.contains("焦点窗") == true)
        let keys = screen.settings.system.shortcuts
        XCTAssertNil(keys.choices[button.command])
        try screen.key(" ", 49)
        XCTAssertEqual(keys.recording, button.command)
        let chord = try screen.event("t", f.second.code, flags: [.control, .shift])
        XCTAssertTrue(screen.window.performKeyEquivalent(with: chord))
        screen.ui.settle()
        let saved = try screen.find("同屏 切换窗口", at: key, page: .system, in: f)
        XCTAssertEqual((saved.control as? NSSwitch)?.state, .on)
        XCTAssertEqual(keys.choices[button.command], ShortcutPreference(key: f.second, enabled: true))
        XCTAssertEqual(SettingsSearchIndex.results(for: "same app next window").first?.key, key)
    }

    func testBrowseCopySearchRecordsALocalShortcutWithNoPinSet() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        let key = "browse-copy-shortcut"
        let location = try screen.find("浏览本屏副本", at: key, page: .system, in: f)
        let button = try XCTUnwrap(location.control as? ShortcutRecordButton)
        XCTAssertEqual(button.accessibilityLabel(), "浏览本屏副本：录制…")
        XCTAssertTrue(button.accessibilityHelp()?.contains("指针所在屏") == true)
        XCTAssertTrue(screen.window.firstResponder === button)
        let keys = screen.settings.system.shortcuts
        XCTAssertNil(keys.choices[button.command])
        try screen.key(" ", 49)
        XCTAssertEqual(keys.recording, button.command)
        XCTAssertTrue(screen.window.performKeyEquivalent(with: try screen.event("t", f.second.code, flags: [.control, .shift])))
        screen.ui.settle()
        let saved = try screen.find("方向键 录制", at: key, page: .system, in: f)
        XCTAssertEqual((saved.control as? NSSwitch)?.state, .on)
        XCTAssertEqual(keys.choices[button.command], ShortcutPreference(key: f.second, enabled: true))
        XCTAssertFalse(SettingsArchive(defaults: f.defaults).items.contains { $0.id == button.command.rawValue })
    }

    func testArrowWindowChoiceIsLocalAndIndependentOfRecordingAndMouseClicks() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let key = "chooseWindowWithArrows"
        XCTAssertNil(f.defaults.object(forKey: key))
        for expected in [true, false] {
            XCTAssertEqual(f.defaults.chooseWindowWithArrows, expected)
            let screen = try SearchSettingsUI(f.defaults)
            defer { screen.close() }
            let result = try screen.find("用方向键选择窗口", at: key, page: .system, in: f)
            let toggle = try XCTUnwrap(result.control as? NSSwitch)
            XCTAssertTrue(screen.window.firstResponder === toggle)
            XCTAssertEqual(toggle.state, expected ? .on : .off)
            try screen.key(" ", 49)
            XCTAssertEqual(f.defaults.object(forKey: key) as? Bool, !expected)
            XCTAssertNil(screen.settings.system.shortcuts.choices[.browseCopy])
            XCTAssertFalse(f.defaults.chooseWindowOnClick)
            XCTAssertFalse(SettingsArchive(defaults: f.defaults).items.contains { $0.id == key })
        }
    }

    func testFindAndRecordPresentationShortcutWithoutTurningOnProtection() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        let keys = screen.settings.system.shortcuts
        let key = "presentation-shortcut"
        let location = try screen.find("开启演示保护", at: key, page: .system, in: f)
        let button = try XCTUnwrap(location.control as? ShortcutRecordButton)
        XCTAssertEqual(button.accessibilityLabel(), "开启演示保护：录制…")
        XCTAssertTrue(screen.window.firstResponder === button)
        XCTAssertNil(keys.choices[button.command])
        try screen.key(" ", 49)
        XCTAssertEqual(keys.recording, button.command)
        let chord = try screen.event("t", f.second.code, flags: [.control, .shift])
        XCTAssertTrue(screen.window.performKeyEquivalent(with: chord))
        screen.ui.settle()
        let saved = try screen.find("演示保护快捷键", at: key, page: .system, in: f)
        XCTAssertEqual((saved.control as? NSSwitch)?.state, .on)
        XCTAssertEqual(keys.choices[button.command], ShortcutPreference(key: f.second, enabled: true))
        XCTAssertFalse(screen.settings.privacy.presentationProtected)
        XCTAssertEqual(SettingsSearchIndex.results(for: "演示保护").first?.key, "presentation")
    }

    func testMoveAndToolsFindTheirOwnRecordersAndPickers() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        let keys = screen.settings.system.shortcuts
        for query in ["小工具快捷键", "小工具定位"] {
            let off = try screen.find(query, at: "tools", page: .tools, in: f)
            XCTAssertEqual((off.control as? NSSwitch)?.state, .off)
        }
        f.defaults.set(true, forKey: ToolPreferences.enabledKey)
        screen.ui.settle()
        let commands: [(String, String, ShortcutAction, ShortcutKey)] = [
            ("焦点窗口 录制", "focused-window-shortcut", .moveFocusedWindow, f.first),
            ("小工具快捷键", "tools-shortcut", .openTools, f.second)
        ]
        for (query, key, action, chord) in commands {
            let location = try screen.find(query, at: key, page: .system, in: f)
            let record = try XCTUnwrap(location.control as? ShortcutRecordButton)
            XCTAssertEqual(record.command, action)
            record.performClick(nil)
            XCTAssertEqual(keys.recording, action)
            XCTAssertTrue(screen.window.firstResponder === record)
            XCTAssertFalse(screen.field.isEnabled)
            screen.ui.settle()
            let flags: NSEvent.ModifierFlags = action == .openTools ? [.control, .shift] : [.option, .command]
            let event = try screen.event(action == .openTools ? "t" : "d", chord.code, flags: flags)
            XCTAssertTrue(screen.window.performKeyEquivalent(with: event))
            XCTAssertNil(keys.recording)
            screen.ui.settle()
        }
        for (query, key, action, chord) in commands {
            let location = try screen.find(query, at: key, page: .system, in: f)
            XCTAssertEqual((location.control as? NSSwitch)?.state, .on)
            XCTAssertEqual(keys.choices[action]?.key, chord)
            let buttons = screen.ui.controls(ShortcutRecordButton.self).filter {
                location.row.bounds.contains($0.convert($0.bounds, to: location.row))
            }
            XCTAssertEqual(buttons.map(\.command), [action])
            try capture(screen.content, key)
        }
        for (query, key, title) in [("目标屏幕 指针", "focused-window-target", "下一屏"),
                                    ("放不下 缩小", "focused-window-fit", "跳过"),
                                    ("小工具定位 声音输出", "tools-shortcut-destination", "顶部")] {
            let location = try screen.find(query, at: key, page: .system, in: f)
            XCTAssertEqual((location.control as? NSPopUpButton)?.titleOfSelectedItem, title)
        }
        let tools = try screen.find("启用小工具", at: "tools", page: .tools, in: f)
        try XCTUnwrap(tools.control as? NSSwitch).performClick(nil)
        screen.ui.settle()
        _ = try screen.find("小工具快捷键", at: "tools", page: .tools, in: f)
        XCTAssertEqual(keys.choices[.openTools]?.key, f.second)
    }

    func testFolderTraySearchRequiresBothFeaturesAndKeepsSettingOutOfV1() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        let title = FolderTrayAction.setting.title
        let folder = try screen.find(title, at: "folders", page: .files, in: f)
        try XCTUnwrap(folder.control as? NSSwitch).performClick(nil)
        screen.ui.settle()
        let tray = try screen.find("快览 加号", at: "tray", page: .files, in: f)
        try XCTUnwrap(tray.control as? NSSwitch).performClick(nil)
        screen.ui.settle()
        let before = try JSONEncoder().encode(SettingsArchive(defaults: f.defaults))
        let option = try screen.find(title, at: FolderTrayAction.setting.key, page: .files, in: f)
        let button = try XCTUnwrap(option.control as? NSSwitch)
        XCTAssertEqual(button.state, .off)
        XCTAssertTrue(screen.window.firstResponder === button)
        try screen.key(" ", 49)
        XCTAssertTrue(f.defaults.folderTrayAvailable)
        XCTAssertTrue(FolderPreviewPreferences(defaults: try XCTUnwrap(UserDefaults(suiteName: f.suite))).showTrayButton)
        XCTAssertEqual(try JSONEncoder().encode(SettingsArchive(defaults: f.defaults)), before)
        f.defaults.set(false, forKey: FileTrayConstants.enabledKey)
        screen.ui.settle()
        XCTAssertFalse(button.isEnabled)
        XCTAssertEqual(button.state, .on)
        _ = try screen.find(title, at: "tray", page: .files, in: f)
    }

    func testFolderFilterPinSwapAndBadgeFindControlsWithoutChangingPreferences() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        let scope = "文件夹 扩展名"
        _ = try screen.find(scope, at: "folders", page: .files, in: f)
        screen.settings.folders.enabled = true
        screen.ui.settle()
        _ = try screen.find(scope, at: "folder-filter", page: .files, in: f)
        let filter = try screen.find("文件名 过滤", at: "folder-filter", page: .files, in: f)
        XCTAssertEqual((filter.control as? NSSwitch)?.state, .off)
        screen.settings.folders.filterCurrentLevel = true
        screen.ui.settle()
        let picker = try screen.find(scope, at: "folder-filter-scope", page: .files, in: f)
        XCTAssertEqual((picker.control as? NSPopUpButton)?.titleOfSelectedItem, "名称包含扩展名")
        try capture(screen.content, "folder-filter-scope")

        screen.window.appearance = NSAppearance(named: .darkAqua)
        let badge = try screen.find("通知徽标 圆点", at: "display-notification-badge", page: .displays, in: f)
        XCTAssertEqual((badge.control as? NSPopUpButton)?.titleOfSelectedItem, "数字")
        try capture(screen.content, "display-notification-badge")
        let range = "交换 整组"
        _ = try screen.find(range, at: "pin-sets", page: .displays, in: f)
        screen.settings.controller.panels.pinSets.setEnabled(true)
        screen.ui.settle()
        _ = try screen.find(range, at: "copy-pin-swap", page: .displays, in: f)
        let swap = try screen.find("固定应用 互换位置", at: "copy-pin-swap", page: .displays, in: f)
        XCTAssertEqual((swap.control as? NSSwitch)?.state, .off)
        f.defaults.set(true, forKey: CopyPinSwapDefaults.enabled)
        screen.ui.settle()
        let choice = try screen.find(range, at: "copy-pin-swap-range", page: .displays, in: f)
        XCTAssertEqual((choice.control as? NSSegmentedControl)?.selectedSegment, 0)
        try capture(screen.content, "copy-pin-swap-range")
    }
}

extension SettingsSidebarSearchTests {
    func testWindowSearchOrderAndHighlightAreIndependentLocalKeyboardToggles() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        let items = [("按匹配程度排序", "window-search-rank"), ("突出显示匹配文字", "window-search-highlight")]
        XCTAssertTrue(f.defaults.windowSearchRankMatches && f.defaults.windowSearchHighlightMatches)
        for (title, key) in items {
            XCTAssertEqual(SettingsSearchIndex.results(for: title).first?.key, key)
            let row = try screen.find(title, at: "window-search", page: .system, in: f)
            XCTAssertEqual((row.control as? NSSwitch)?.state, .off)
        }
        try screen.key(" ", 49)
        XCTAssertTrue(f.defaults.windowSearchEnabled)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let before = try encoder.encode(SettingsArchive(defaults: f.defaults))
        for (title, key) in items {
            let row = try screen.find(title, at: key, page: .system, in: f)
            let toggle = try XCTUnwrap(row.control as? NSSwitch)
            XCTAssertTrue(screen.window.firstResponder === toggle)
            XCTAssertEqual(toggle.state, .on)
            try screen.key(" ", 49)
            XCTAssertEqual(toggle.state, .off)
            let reader = try XCTUnwrap(UserDefaults(suiteName: f.suite))
            XCTAssertFalse(reader.windowSearchRankMatches)
            XCTAssertEqual(reader.windowSearchHighlightMatches, key == "window-search-rank")
        }
        XCTAssertEqual(try encoder.encode(SettingsArchive(defaults: f.defaults)), before)
    }

    func testWindowSearchMinimizeRequiresSearchAndRemainsLocal() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        let name = "允许最小化所选窗口"
        let prerequisite = try screen.find(name, at: "window-search", page: .system, in: f)
        let enabled = try XCTUnwrap(prerequisite.control as? NSSwitch)
        XCTAssertEqual(enabled.state, .off)
        enabled.performClick(nil)
        screen.ui.settle()
        let row = try screen.find("窗口搜索 ⌃回车", at: "window-search-minimize", page: .system, in: f)
        let toggle = try XCTUnwrap(row.control as? NSSwitch)
        XCTAssertTrue(screen.window.firstResponder === toggle)
        XCTAssertEqual(toggle.state, .off)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let before = try encoder.encode(SettingsArchive(defaults: f.defaults))
        toggle.performClick(nil)
        screen.ui.settle()
        XCTAssertEqual(toggle.state, .on)
        let reader = try XCTUnwrap(UserDefaults(suiteName: f.suite))
        XCTAssertTrue(reader.windowSearchMinimize)
        XCTAssertEqual(try encoder.encode(SettingsArchive(defaults: reader)), before)
    }
}

extension SettingsSidebarSearchTests {
    func testPinSeparatorFindsFirstUsableRowAndRetiresOnProtection() throws {
        let f = ShortcutFixture(), apps = ToolApplications()
        defer { f.cleanUp(); apps.clean() }
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        let store = screen.settings.controller.panels.pinSets
        let title = PinSetDefaults.separatorTitle
        _ = try screen.find("分隔线", at: "pin-sets", page: .displays, in: f)
        store.setEnabled(true)
        screen.ui.settle()
        _ = try screen.find(title, at: "global-pins", page: .displays, in: f)
        store.create()
        let id = try XCTUnwrap(store.active?.id)
        store.add(try apps.make("第一项", identifier: "test.first"), to: id)
        screen.ui.settle()
        _ = try screen.find(title, at: "pin-apps", page: .displays, in: f)
        let longName = String(repeating: "应用名称", count: 15)
        store.add(try apps.make(longName, identifier: "test.second"), to: id)
        screen.ui.settle()
        let archive = PortableSetting.snapshot(f.defaults)
        let row = try screen.find("固定应用 分段", at: PinSetDefaults.separatorKey, page: .displays, in: f)
        let button = try XCTUnwrap(row.control as? NSButton)
        XCTAssertEqual(button.title, title)
        XCTAssertEqual(button.accessibilityLabel(), "\(longName)，\(title)")
        XCTAssertEqual(button.cell?.accessibilityRole(), .checkBox)
        XCTAssertTrue(screen.window.firstResponder === button)
        XCTAssertEqual(button.state, .off)
        try screen.key(" ", 49)
        XCTAssertEqual(button.state, .on)
        XCTAssertEqual(PinSetStore(defaults: f.defaults).active?.separatorBefore, ["test.second"])
        XCTAssertEqual(PortableSetting.snapshot(f.defaults), archive)
        let retained = try XCTUnwrap((button.target as? SettingsButton.Coordinator)?.action)
        screen.settings.privacy.presentationProtected = true
        screen.ui.settle()
        XCTAssertTrue(screen.ui.controls(NSButton.self).allSatisfy { $0.title != title })
        screen.settings.privacy.presentationProtected = false
        retained()
        XCTAssertEqual(store.active?.separatorBefore, ["test.second"])
    }
}

extension SettingsSidebarSearchTests {
    func testPreviousWindowSearchLeadsToRecorderThenSavedSwitch() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        let key = "previous-window-shortcut"
        let result = try screen.find("切回上一窗口", at: key, page: .system, in: f)
        let button = try XCTUnwrap(result.control as? ShortcutRecordButton)
        XCTAssertTrue(screen.window.firstResponder === button)
        XCTAssertEqual(button.accessibilityLabel(), "切回上一窗口：录制…")
        XCTAssertTrue(button.accessibilityHelp()?.contains("悬停预览") == true)
        XCTAssertTrue(button.accessibilityHelp()?.contains("原屏") == true)
        let keys = screen.settings.system.shortcuts
        XCTAssertNil(keys.choices[button.command])
        try screen.key(" ", 49)
        XCTAssertEqual(keys.recording, button.command)
        let chord = try screen.event("t", f.second.code, flags: [.control, .shift])
        XCTAssertTrue(screen.window.performKeyEquivalent(with: chord))
        screen.ui.settle()
        let saved = try screen.find("两窗 往返", at: key, page: .system, in: f)
        XCTAssertEqual((saved.control as? NSSwitch)?.state, .on)
        XCTAssertEqual(keys.choices[button.command], ShortcutPreference(key: f.second, enabled: true))
        XCTAssertEqual(SettingsSearchIndex.results(for: "previous window").first?.key, key)
    }
}

extension SettingsSidebarSearchTests {
    func testAdjacentFocusSearchFindsFourRecordersAndTheirSwitchesWithoutEnablingSearch() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let screen = try SearchSettingsUI(f.defaults)
        defer { screen.close() }
        let keys = screen.settings.system.shortcuts
        for (index, direction) in WindowMoveDirection.allCases.enumerated() {
            let key = direction.focusSearchKey
            let location = try screen.find(direction.focusTitle, at: key, page: .system, in: f)
            let button = try XCTUnwrap(location.control as? ShortcutRecordButton)
            XCTAssertTrue(screen.window.firstResponder === button)
            XCTAssertEqual(button.command, direction.focusAction)
            XCTAssertTrue(button.accessibilityHelp()?.contains("不移动窗口") == true)
            try screen.key(" ", 49)
            XCTAssertEqual(keys.recording, direction.focusAction)
            let chord = try screen.event(["a", "s", "d", "f"][index], UInt16(index), flags: [.control, .shift])
            XCTAssertTrue(screen.window.performKeyEquivalent(with: chord))
            screen.ui.settle()
            let saved = try screen.find("focus monitor " + direction.rawValue, at: key, page: .system, in: f)
            XCTAssertEqual((saved.control as? NSSwitch)?.state, .on)
            XCTAssertNil(keys.choices[direction.action])
        }
        XCTAssertFalse(f.defaults.windowSearchEnabled)
        XCTAssertEqual(keys.choices.count, 4)
    }
}
