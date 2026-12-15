import AppKit
import XCTest
@testable import DockEcho

@MainActor
final class CopySettingsMenuTests: XCTestCase {
    private let title = "设置此屏副本…"

    func testOnlyApplicationMenusAppendOneNativeSettingsCommand() throws {
        _ = NSApplication.shared
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let copy = try PinSetCopy(PinSetStore(defaults: f.defaults), systemPin: DockPreviewSample.photos.url, running: [])
        defer { copy.host.copiesHidden = true }
        let app = DockEchoSettings.isolated(f.defaults, controller: copy.host).isolatedHost().app
        copy.icons.trashIsFull = { false }
        func menu(_ index: Int) throws -> NSMenu {
            let event = try copy.event(.rightMouseDown, index: index)
            let result = try XCTUnwrap(copy.icons.menu(for: event))
            result.update()
            return result
        }
        let original = try copy.icons.items.indices.map {
            copy.icons.items[$0].isTile ? try menu($0).items.map(\.title) : []
        }
        let status = app.startCommands()
        defer { app.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
        XCTAssertNil(status.item(withTitle: title))
        XCTAssertNotNil(status.item(withTitle: CopyStatus.menuTitle))
        let before = f.defaults.persistentDomain(forName: f.suite) as NSDictionary?
        for (index, item) in copy.icons.items.enumerated() where item.isTile {
            let list = try menu(index)
            let old = original[index]
            if item.kind == .app {
                XCTAssertEqual(list.items.map(\.title), old + ["", title])
                let row = try XCTUnwrap(list.item(withTitle: title))
                XCTAssertTrue(list.items[list.numberOfItems - 2].isSeparatorItem)
                XCTAssertTrue(row.isEnabled && !row.isHidden)
                XCTAssertNil(row.view)
                XCTAssertEqual(row.keyEquivalent, "")
            } else {
                XCTAssertEqual(list.items.map(\.title), old)
            }
        }
        XCTAssertEqual(f.defaults.persistentDomain(forName: f.suite) as NSDictionary?, before)
        PreviewPrivacy(defaults: f.defaults).presentationProtected = true
        XCTAssertNil(try copy.finder().item(withTitle: title))
    }

    func testRetainedMenuNeverFollowsAReusedNumberOrDetachedCopy() throws {
        _ = NSApplication.shared
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let key = ScreenGeometry.displayKey(screen)
        let copy = try PinSetCopy(PinSetStore(defaults: f.defaults), systemPin: DockPreviewSample.photos.url, running: [])
        defer { copy.host.copiesHidden = true }
        var destinations = [String]()
        copy.host.panels.showCopySettings = { destinations.append($0) }
        let before = f.defaults.persistentDomain(forName: f.suite) as NSDictionary?
        func trigger(after change: () throws -> Void) throws {
            let list = try copy.finder()
            let row = try XCTUnwrap(list.item(withTitle: title))
            XCTAssertTrue(row.isEnabled)
            XCTAssertEqual(row.representedObject as? String, key)
            try change()
            list.performActionForItem(at: list.index(of: row))
        }
        try trigger { copy.host.connectedScreens = { [] } }
        copy.host.connectedScreens = { [screen] }
        let replacement = UUID().uuidString
        try trigger { copy.host.displayKey = { _ in replacement } }
        copy.host.displayKey = ScreenGeometry.displayKey
        try trigger { copy.host.connectedScreens = { [screen, screen] } }
        let ambiguous = try copy.finder()
        ambiguous.update()
        let disabled = try XCTUnwrap(ambiguous.item(withTitle: title))
        XCTAssertFalse(disabled.isEnabled)
        XCTAssertNil(disabled.action)
        XCTAssertNotNil(disabled.toolTip)
        copy.host.connectedScreens = { [screen] }
        try trigger { copy.window.screenWillChange() }
        try trigger { _ = try copy.finder() }
        XCTAssertTrue(destinations.isEmpty)
        try trigger {}
        XCTAssertEqual(destinations, [key])
        try trigger { copy.host.copiesHidden = true }
        XCTAssertEqual(destinations, [key])
        XCTAssertEqual(f.defaults.persistentDomain(forName: f.suite) as NSDictionary?, before)
    }
}
