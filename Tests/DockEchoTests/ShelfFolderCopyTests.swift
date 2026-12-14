import AppKit
import XCTest
@testable import DockEcho

@MainActor
final class ShelfFolderCopyTests: XCTestCase {
    func testProjectPerGroupWithoutLosingRunningFilterSlotsOrSystemSection() throws {
        let f = try OverlapFixture(), files = try TrayCopyFixture(), apps = ToolApplications()
        defer { f.close(); apps.clean() }
        let common = try files.folder("已有")
        let first = try ShelfFolder(files.folder("开发/交付")), second = try ShelfFolder(files.folder("设计/交付"))
        let systemFile = try files.file()
        let sets = f.host.panels.pinSets
        let tool = try apps.make("工具", identifier: "test.tool"), peer = try apps.make("辅助", identifier: "test.peer")
        var builds = 0
        f.host.buildItems = { settings, _, defaults, group in
            builds += 1
            return DockModel.items(settings: settings, urls: [peer], runningIDs: ["test.peer", TrashMenuConstants.finderID],
                                   defaults: defaults, fixed: group) { key in
                key == "persistent-others" ? [common, systemFile].map {
                    ["tile-data": ["file-data": ["_CFURLString": $0.absoluteString]]]
                } : []
            }
        }
        f.defaults.set(true, forKey: FileTrayConstants.enabledKey)
        f.defaults.set(true, forKey: WindowPinDefaults.enabled)
        f.host.applyDockSnapshot(DockSettings())
        sets.setEnabled(true)
        sets.create()
        let group = try XCTUnwrap(sets.active?.id)
        sets.add(tool, to: group)
        f.save(DisplayPreferences(pinSetID: group, hidesRunningApps: true, excludedRunningAppIDs: ["test.peer"]), f.main)
        sets.select(nil)
        let window = try XCTUnwrap(f.copies[ScreenGeometry.displayID(f.main)])
        let left = try XCTUnwrap(f.copies[ScreenGeometry.displayID(f.left)])
        let icons = try XCTUnwrap((window.contentView as? DockRootView)?.icons)
        let finder = try XCTUnwrap(NSRunningApplication.runningApplications(withBundleIdentifier: TrashMenuConstants.finderID).first)
        icons.frontmostApplication = { finder }
        ActiveAppMark.accentLine.save(defaults: f.defaults)
        let before = window.items, count = builds
        XCTAssertEqual(before.filter { $0.kind == .folder }.map(\.url), [common, systemFile])
        XCTAssertEqual(left.items.filter(\.runningOnly).map(\.url), [peer])
        XCTAssertFalse(before.contains(where: \.runningOnly))
        let selected = try ShelfFolder(common)
        var current = ShelfFolders(enabled: true, folders: [first, selected, second])
        XCTAssertTrue(current.save(replacing: ShelfFolders(), in: f.defaults))
        XCTAssertEqual(window.items.filter { $0.kind == .folder }.map(\.url), [first.url, common, second.url, systemFile])
        XCTAssertEqual(window.items.compactMap(\.shelf), current.folders)
        XCTAssertFalse(window.items.contains(where: \.runningOnly))
        XCTAssertNotNil(icons.accessibilityLabel())
        XCTAssertEqual(left.items.filter(\.runningOnly).map(\.url), [peer])
        XCTAssertTrue(left.items.compactMap(\.shelf).isEmpty, "No private icons on an unrecognized screen")
        XCTAssertFalse(f.host.diagnostics().joined().contains(files.root.path))
        var activated: [URL] = []
        f.host.activateItem = { item, _ in activated.append(item.url) }
        for index in 0...3 { f.host.activatePin(at: index, on: window.displayID) }
        XCTAssertEqual(activated, [tool])
        current.customOnly = true
        current.folders.swapAt(0, 2)
        XCTAssertTrue(current.save(replacing: try XCTUnwrap(ShelfFolders.load(f.defaults)), in: f.defaults))
        XCTAssertEqual(window.items.filter { $0.kind == .folder }.map(\.url), [second.url, common, first.url])
        XCTAssertEqual(window.items.suffix(3).map(\.kind), [.windowPins, .fileTray, .trash])
        XCTAssertEqual(window.items.compactMap(\.pin).map(\.url), [tool])
        XCTAssertNotNil(icons.accessibilityLabel())
        f.privacy.paused = true
        XCTAssertTrue(window.items.compactMap(\.shelf).isEmpty)
        f.privacy.paused = false
        XCTAssertEqual(window.items.compactMap(\.shelf), current.folders)
        f.privacy.presentationProtected = true
        XCTAssertEqual(window.items, window.items.filter { $0.kind == .app || $0.kind == .separator || $0.kind == .trash })
        f.privacy.presentationProtected = false
        XCTAssertEqual(window.items.compactMap(\.shelf), current.folders)
        current.enabled = false
        XCTAssertTrue(current.save(replacing: try XCTUnwrap(ShelfFolders.load(f.defaults)), in: f.defaults))
        XCTAssertEqual(window.items, before)
        XCTAssertEqual(builds, count, "Do not rescan either cached group for a folder edit")
    }

    func testThreeEdgesAndRetainedMenuNeverOpenOrRevealAReplacement() throws {
        _ = NSApplication.shared
        let f = try TrayCopyFixture()
        let folder = try ShelfFolder(f.folder("常用"))
        let shelf = ShelfFolders(enabled: true, folders: [folder])
        XCTAssertTrue(shelf.save(replacing: ShelfFolders(), in: f.defaults))
        let copy = try PinSetCopy(PinSetStore(defaults: f.defaults), systemPin: TrashMenuConstants.finderURL, running: [])
        defer { copy.host.copiesHidden = true }
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let icons = copy.icons, window = copy.window
        var opened = [URL](), revealed = [URL](), hovered = [ShelfFolder]()
        icons.mouseShortcuts.actions.activate = { item, _ in opened.append(item.url) }
        icons.mouseShortcuts.actions.reveal = { revealed.append($0) }
        copy.host.onHover = { event in
            if case .folder(let url, let target) = event, let saved = target.pinnedItem?.shelf {
                XCTAssertEqual(url, saved.url)
                hovered.append(saved)
            }
        }
        func event(_ type: NSEvent.EventType) throws -> NSEvent {
            window.contentView?.layoutSubtreeIfNeeded()
            let tiles = icons.items.filter(\.isTile)
            let index = try XCTUnwrap(tiles.firstIndex { $0.shelf == folder })
            let layers = try XCTUnwrap(icons.layer?.sublayers).filter { $0.contents != nil }
            XCTAssertEqual(tiles.count, layers.count)
            let rect = layers[index].frame
            let location = icons.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
            return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
                timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        func click() throws {
            icons.mouseDown(with: try event(.leftMouseDown))
            icons.mouseUp(with: try event(.leftMouseUp))
        }
        func menu() throws -> NSMenu {
            let list = try XCTUnwrap(icons.menu(for: event(.rightMouseDown)))
            list.update()
            return list
        }
        for edge in [DockOrientation.bottom, .left, .right] {
            window.resetHover()
            window.update(items: window.items, settings: DockSettings(magnification: true, orientation: edge),
                          on: screen, style: DockStyle(reduceMotion: true))
            XCTAssertFalse(icons.metrics.settings.magnification)
            icons.mouseMoved(with: try event(.mouseMoved))
            try click()
            let list = try menu()
            for label in ["Open", "Show in Finder"] {
                let row = try XCTUnwrap(list.item(withTitle: label))
                list.performActionForItem(at: list.index(of: row))
            }
        }
        XCTAssertEqual(hovered, Array(repeating: folder, count: 3))
        XCTAssertEqual(opened, Array(repeating: folder.url, count: 6))
        XCTAssertEqual(revealed, Array(repeating: folder.url, count: 3))
        let stale = try menu()
        let old = try XCTUnwrap(stale.item(withTitle: "Open"))
        let action = try XCTUnwrap(old.action)
        XCTAssertTrue(ShelfFolders().save(replacing: shelf, in: f.defaults))
        XCTAssertTrue(stale.items.isEmpty)
        XCTAssertNil(old.representedObject)
        XCTAssertTrue(shelf.save(replacing: ShelfFolders(), in: f.defaults))
        NSApp.sendAction(action, to: icons, from: old)
        let retained = try menu()
        try FileManager.default.moveItem(at: folder.url, to: f.root.appendingPathComponent("旧"))
        _ = try f.folder("常用")
        try click()
        for label in ["Open", "Show in Finder"] {
            let row = try XCTUnwrap(retained.item(withTitle: label))
            retained.performActionForItem(at: retained.index(of: row))
        }
        XCTAssertEqual(opened.count, 6)
        XCTAssertEqual(revealed.count, 3)
        let unavailable = try menu()
        XCTAssertNotNil(unavailable.item(withTitle: ShelfFolderDefaults.unavailable))
        XCTAssertNil(unavailable.item(withTitle: "Open"))
        f.defaults.set(true, forKey: PreviewPrivacyKeys.presentation)
        XCTAssertTrue(unavailable.items.isEmpty)
        XCTAssertFalse(icons.hovering)
    }
}
