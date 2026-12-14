import AppKit
import Carbon.HIToolbox
import XCTest
@testable import DockEcho

@MainActor
final class WindowSearchMoveTests: XCTestCase {
    private func optionReturn(_ panel: WindowSearchPanel, repeating: Bool = false) throws {
        let key = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .option,
            timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: "\r",
            charactersIgnoringModifiers: "\r", isARepeat: repeating, keyCode: UInt16(kVK_Return)))
        panel.sendEvent(key)
    }

    func testLegacyPreferencesAndPlainReturnDoNotRequestAMove() throws {
        let f = try MoveSearchFixture()
        defer { f.stop() }
        let defaults = f.keys.defaults
        defaults.set(true, forKey: WindowSearchDefaults.frontOnly)
        XCTAssertFalse(defaults.windowSearchMoveHere)
        let disabled = try f.open()
        XCTAssertNil(disabled.onMove)
        XCTAssertTrue(disabled.query.accessibilityCustomActions()?.isEmpty != false)
        try optionReturn(disabled)
        XCTAssertTrue(f.pair.writes.isEmpty)
        defaults.set(true, forKey: WindowSearchDefaults.moveHere)
        let reopened = try XCTUnwrap(UserDefaults(suiteName: f.keys.suite))
        XCTAssertTrue(reopened.windowSearchMoveHere && reopened.windowSearchFrontOnly)
        let enabled = try f.open()
        XCTAssertNotNil(enabled.onMove)
        XCTAssertNil(enabled.tableView(enabled.table, viewFor: nil, row: -1))
        XCTAssertNil(enabled.tableView(enabled.table, viewFor: nil, row: enabled.table.numberOfRows))
        XCTAssertEqual(enabled.query.accessibilityHelp(), WindowSearchDefaults.moveHelp)
        try enabled.pressSearchKey(kVK_DownArrow)
        try enabled.pressSearchKey(kVK_Return)
        f.wait { f.search.panel == nil }
        XCTAssertTrue(CFEqual(try XCTUnwrap(f.focused.last?.element), f.elements[1]))
        XCTAssertTrue(f.pair.writes.isEmpty)
    }

    func testMarkedTextAndRepeatNeverTriggerAnAction() throws {
        let f = try MoveSearchFixture()
        defer { f.stop() }
        f.keys.defaults.set(true, forKey: WindowSearchDefaults.moveHere)
        let panel = try f.open()
        var actions = 0
        panel.onChoose = { _ in actions += 1 }
        panel.onMove = { _ in actions += 1 }
        let action = try XCTUnwrap(panel.query.accessibilityCustomActions()?.first?.handler)
        try optionReturn(panel, repeating: true)
        let editor = try XCTUnwrap(panel.query.currentEditor() as? NSTextView)
        for option in [false, true] {
            editor.setMarkedText("同名", selectedRange: NSRange(location: 2, length: 0),
                                 replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
            XCTAssertTrue(editor.hasMarkedText())
            XCTAssertFalse(action())
            XCTAssertFalse(panel.control(panel.query, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))))
            if option { try optionReturn(panel) }
            else { try panel.pressSearchKey(kVK_Return) }
            editor.unmarkText()
            XCTAssertEqual(actions, 0)
        }
        try panel.typeSearch("同名")
        XCTAssertTrue(action())
        XCTAssertEqual(actions, 1)
        f.search.dismiss()
        XCTAssertFalse(action())
    }

    func testOnlySelectedTwinMovesToOpeningDisplayAndSharedUndoRestoresIt() throws {
        let f = try MoveSearchFixture()
        let previous = MoveUndo.current
        let undo = MoveUndo(defaults: f.keys.defaults, privacy: f.privacy,
                            displays: { f.screens }, access: f.pair.access.windows, idle: { true })
        MoveUndo.current = undo
        defer { MoveUndo.current = previous; f.stop() }
        f.keys.defaults.set(true, forKey: WindowSearchDefaults.moveHere)
        let before = f.pair.frames
        let panel = try f.open()
        try panel.pressSearchKey(kVK_DownArrow)
        try optionReturn(panel)
        f.wait { undo.notice != nil }
        guard case .available(let number) = undo.notice else { return XCTFail("missing undo") }
        XCTAssertNil(f.search.panel)
        XCTAssertEqual(f.pair.writes, [1])
        XCTAssertTrue(f.screens[0].visible.contains(f.pair.frames[1]))
        XCTAssertTrue(CFEqual(try XCTUnwrap(f.focused.first?.element), f.elements[1]))
        undo.undo(number)
        f.wait { undo.notice == .restored }
        XCTAssertEqual(f.pair.frames, before)
    }

    func testChangesBeforeQueuedValidationNeverRetargetOrWrite() throws {
        for reason in ["selection", "filter", "disconnect", "permission", "privacy", "disabled", "closed", "drag", "dismiss"] {
            let f = try MoveSearchFixture()
            defer { f.stop() }
            f.keys.defaults.set(true, forKey: WindowSearchDefaults.moveHere)
            let panel = try f.open()
            try panel.pressSearchKey(kVK_DownArrow)
            let gate = DispatchSemaphore(value: 0)
            WindowMover.queue.async { _ = gate.wait(timeout: .now() + 3) }
            try optionReturn(panel)
            switch reason {
            case "selection": try panel.pressSearchKey(kVK_UpArrow)
            case "filter": panel.localOnly.performClick(nil)
            case "disconnect": f.screens.removeLast()
            case "permission": f.authorized = false
            case "privacy": f.privacy.excludeApp(f.pair.members[0].owner.bundleID, true)
            case "disabled": f.keys.defaults.set(false, forKey: WindowSearchDefaults.moveHere)
            case "closed": f.elements.removeLast()
            case "drag": f.search.idle = { false }
            default: f.search.dismiss()
            }
            gate.signal()
            var finished = false
            WindowMover.queue.async { DispatchQueue.main.async { finished = true } }
            f.wait { finished }
            XCTAssertTrue(f.pair.writes.isEmpty && f.focused.isEmpty, reason)
            if reason == "closed" { XCTAssertTrue(panel.scope.stringValue.contains("不可移动")) }
        }
    }

    func testLocalAndMinimizedExplainWhyAndKeepOrdinaryReturn() throws {
        let f = try MoveSearchFixture()
        defer { f.stop() }
        f.keys.defaults.set(true, forKey: WindowSearchDefaults.moveHere)
        f.pair.frames[0] = f.screens[0].visible.insetBy(dx: 50, dy: 50)
        f.minimized = true
        let panel = try f.open()
        try optionReturn(panel)
        XCTAssertEqual(panel.scope.stringValue, "窗口已在本屏")
        try panel.pressSearchKey(kVK_DownArrow)
        XCTAssertEqual(panel.scope.stringValue, "全部应用")
        try optionReturn(panel)
        XCTAssertEqual(panel.scope.stringValue, "请先还原窗口")
        try panel.pressSearchKey(kVK_Return)
        f.wait { f.search.panel == nil }
        XCTAssertEqual(f.focused.map(\.isMinimized), [true])
        XCTAssertTrue(f.pair.writes.isEmpty)
    }
}

@MainActor final class MoveSearchFixture {
    let keys = ShortcutFixture()
    let pair = PairFixture()
    let primary: NSScreen
    var screens: [MoveDisplay]
    var elements: [AXUIElement]
    var authorized = true
    var minimized = false
    var readMinimized: ((AXUIElement) -> Bool?)?
    var focused = [WindowInfo]()
    lazy var privacy = PreviewPrivacy(defaults: keys.defaults) { [unowned self] _ in
        screens.map { PreviewPrivacyDisplay(id: $0.key, name: "模拟", frame: ScreenGeometry.cocoa(fromQuartz: $0.frame)) }
    }
    var search: WindowSearchController!

    init() throws {
        _ = NSApplication.shared
        primary = try XCTUnwrap(NSScreen.screens.first)
        let main = try XCTUnwrap(MoveDisplay.connected().first)
        let left = pair.screen
        let offset = -left.frame.width
        screens = [main, MoveDisplay(id: main.id &+ 1, key: left.key,
            frame: left.frame.offsetBy(dx: offset, dy: 0), visible: left.visible.offsetBy(dx: offset, dy: 0))]
        pair.frames = pair.original.map { $0.offsetBy(dx: offset, dy: 0) }
        elements = pair.members.prefix(2).map(\.target.element)
        keys.defaults.set(true, forKey: WindowSearchDefaults.enabled)
        let height = main.frame.height
        let catalog = WindowSearchCatalog(windows: { [unowned self] _ in elements },
            frame: { [pair] element, _, _ in
                let index = pair.members.firstIndex { CFEqual(element, $0.target.element) }!
                return ScreenGeometry.cocoa(fromQuartz: pair.frames[index], primaryHeight: height)
            }, minimized: { [unowned self] in
                if let readMinimized { return readMinimized($0) }
                return minimized && CFEqual($0, elements[1])
            }, title: { _ in "同名" })
        search = WindowSearchController(defaults: keys.defaults, privacy: privacy, catalog: catalog,
            applications: { [pair] _ in [pair.members[0].owner] }, hasAccess: { [unowned self] in authorized },
            present: { _ in }, focus: { [unowned self] in focused.append($0) }, explainAccess: { XCTFail() })
        search.moveAccess = pair.access
        search.idle = { true }
        search.windowID = { [pair] element in pair.members.first { CFEqual($0.target.element, element) }!.target.windowID }
        search.displays = { [unowned self] in screens }
    }

    func open() throws -> WindowSearchPanel {
        search.show(on: primary)
        let panel = try XCTUnwrap(search.panel)
        wait { !panel.loading }
        XCTAssertEqual(panel.table.numberOfRows, 2)
        return panel
    }

    func wait(_ done: () -> Bool) {
        let end = Date().addingTimeInterval(2)
        while !done() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(done())
    }

    func stop() {
        search.dismiss()
        keys.cleanUp()
    }
}
