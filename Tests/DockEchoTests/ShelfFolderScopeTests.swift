import AppKit
import XCTest
@testable import DockEcho

@MainActor
final class ShelfFolderScopeTests: XCTestCase {
    func testLegacyAndBrokenRowsReserveTheirPathsWithoutBroadeningOnSave() throws {
        let f = try TrayCopyFixture()
        let x = try ShelfFolder(f.folder("公开/交付")), y = try ShelfFolder(f.folder("指定/交付"))
        let z = try f.file()
        let system = [y.url, z].map { DockItem(id: $0.path, url: $0, name: "系统", isRunning: false, kind: .folder) }
        let legacy = ShelfFolders(enabled: true, folders: [x, y])
        let data = try PropertyListEncoder().encode(legacy)
        var raw = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        var rows = try XCTUnwrap(raw["folders"] as? [[String: Any]])
        XCTAssertTrue(rows.allSatisfy { Set($0.keys) == ["url", "id"] })
        XCTAssertEqual(try PropertyListDecoder().decode(ShelfFolders.self, from: data), legacy)
        let group = UUID()
        for bad in ["", "not-a-uuid", 0, ["position": 1]] as [Any] {
            rows[1]["pinSetID"] = bad
            raw["folders"] = rows
            f.defaults.set(try PropertyListSerialization.data(fromPropertyList: raw, format: .binary, options: 0),
                           forKey: ShelfFolderDefaults.key)
            let shelf = try XCTUnwrap(ShelfFolders.load(f.defaults))
            XCTAssertEqual(shelf.folders.map(\.scope), [.all, .invalid])
            let visible = DockModel.addingShelf(shelf, to: system, visible: true, effectiveID: group)
            XCTAssertEqual(visible.map(\.url), [x.url, z])
            XCTAssertEqual(visible.first?.name, "交付")
            var next = shelf
            next.customOnly = true
            next.folders.reverse()
            XCTAssertTrue(next.save(replacing: shelf, in: f.defaults))
            XCTAssertEqual(ShelfFolders.load(f.defaults), next)
            XCTAssertEqual(DockModel.addingShelf(next, to: system, visible: true).map(\.url), [x.url])
            next.enabled = false
            XCTAssertEqual(DockModel.addingShelf(next, to: system, visible: true).map(\.url), [z])
        }
    }

    func testCopiesResolveEmptyGroupsIndependentlyAndNeverInheritByName() throws {
        _ = NSApplication.shared
        let f = try TrayCopyFixture()
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let a = SampleScreen(0xBC01, screen.frame.offsetBy(dx: -screen.frame.width, dy: 0))
        let b = SampleScreen(0xBC02, screen.frame.offsetBy(dx: screen.frame.width, dy: 0))
        let dock = SampleDock(id: ScreenGeometry.displayID(screen))
        let privacy = PreviewPrivacy(defaults: f.defaults) { _ in
            [a, b].map { PreviewPrivacyDisplay(id: ScreenGeometry.displayKey($0), name: "测试", frame: $0.frame) }
        }
        var copies = [CGDirectDisplayID: DockWindow]()
        let host = DockController(realDock: dock, defaults: f.defaults, cover: dock, privacy: privacy) {
            copies[$0.displayID] = $0
        }
        defer { host.copiesHidden = true }
        let x = try ShelfFolder(f.folder("共用"))
        var y = try ShelfFolder(f.folder("开发"))
        let z = try f.file()
        let sets = host.panels.pinSets
        sets.setEnabled(true)
        sets.create()
        let dev = try XCTUnwrap(sets.active?.id)
        y.scope = .group(dev)
        sets.create()
        let review = try XCTUnwrap(sets.active?.id)
        let key = ScreenGeometry.displayKey(a)
        DisplayPreferences(pinSetID: dev).save(for: key, defaults: f.defaults)
        host.connectedScreens = { [screen, a, b] }
        host.buildItems = { _, _, _, _ in
            [y.url, z].map { DockItem(id: $0.path, url: $0, name: "系统", isRunning: false, kind: .folder) }
        }
        host.applyDockSnapshot(DockSettings())
        let left = try XCTUnwrap(copies[a.number]), right = try XCTUnwrap(copies[b.number])
        let shelf = ShelfFolders(enabled: true, folders: [x, y])
        XCTAssertTrue(shelf.save(replacing: ShelfFolders(), in: f.defaults))
        let saved = f.defaults.data(forKey: ShelfFolderDefaults.key)
        func check(_ first: Bool, _ second: Bool, line: UInt = #line) {
            for (copy, allowed) in [(left, first), (right, second)] {
                XCTAssertEqual(copy.items.map(\.url), allowed ? [x.url, y.url, z] : [x.url, z], line: line)
                XCTAssertEqual(copy.items.compactMap(\.shelf), allowed ? [x, y] : [x], line: line)
            }
            XCTAssertEqual(f.defaults.data(forKey: ShelfFolderDefaults.key), saved, line: line)
        }
        check(true, false)
        sets.select(dev)
        check(true, true)
        sets.select(nil)
        check(true, false)
        sets.setEnabled(false)
        check(false, false)
        sets.setEnabled(true)
        check(true, false)
        privacy.excludeDisplay(key, true)
        XCTAssertEqual(left.items.map(\.url), [z])
        privacy.presentationProtected = true
        XCTAssertTrue(left.items.isEmpty && right.items.isEmpty)
        privacy.presentationProtected = false
        XCTAssertEqual(left.items.map(\.url), [z])
        privacy.excludeDisplay(key, false)
        sets.select(dev)
        sets.rename(dev, to: "同名")
        check(true, true)
        sets.delete(dev)
        sets.create()
        sets.rename(try XCTUnwrap(sets.active?.id), to: "同名")
        check(false, false)
        sets.select(review)
        check(false, false)
        XCTAssertTrue(y.isCurrent)
        let diagnostics = host.diagnostics().joined()
        XCTAssertTrue(host.hasScopedFolders)
        for value in [dev.uuidString, f.root.path, key, String(b.number)] {
            XCTAssertFalse(diagnostics.contains(value))
        }
        XCTAssertTrue(ShelfFolders(enabled: true, folders: [x]).save(replacing: shelf, in: f.defaults))
        XCTAssertFalse(host.hasScopedFolders)
        XCTAssertTrue(host.diagnostics().contains { $0.hasPrefix("Copy on display ") })
    }

    func testRetiredMenuHoverAndDragCannotFollowAChangedStripOrReconnect() throws {
        _ = NSApplication.shared
        let f = try TrayCopyFixture()
        let sets = PinSetStore(defaults: f.defaults)
        sets.setEnabled(true)
        sets.create()
        let group = try XCTUnwrap(sets.active?.id)
        var folder = try ShelfFolder(f.folder("资料"))
        folder.scope = .group(group)
        let file = try f.file(in: "资料")
        f.defaults.set(true, forKey: FileTrayConstants.enabledKey)
        XCTAssertTrue(ShelfFolders(enabled: true, folders: [folder]).save(replacing: ShelfFolders(), in: f.defaults))
        let copy = try PinSetCopy(sets, systemPin: TrashMenuConstants.finderURL, running: [])
        defer { copy.host.copiesHidden = true }
        let icons = copy.icons
        let index = try XCTUnwrap(icons.items.firstIndex { $0.shelf == folder })
        let hover = try XCTUnwrap(icons.folderCheck(for: icons.items[index]))
        XCTAssertTrue(hover())
        let menu = try XCTUnwrap(icons.menu(for: copy.event(.rightMouseDown, index: index)))
        let row = try XCTUnwrap(menu.item(withTitle: "Open"))
        let action = try XCTUnwrap(row.action)
        let drag = FileDrag()
        defer { drag.draggingPasteboard.releaseGlobally() }
        drag.draggingDestinationWindow = copy.window
        drag.draggingSourceOperationMask = .copy
        XCTAssertTrue(drag.draggingPasteboard.writeObjects([file as NSURL]))
        drag.draggingLocation = try copy.event(.leftMouseDragged, index: index).locationInWindow
        XCTAssertEqual(icons.draggingEntered(drag), [])
        sets.select(nil)
        XCTAssertFalse(hover())
        XCTAssertTrue(menu.items.isEmpty)
        XCTAssertNil(row.representedObject)
        let tray = try XCTUnwrap(icons.items.firstIndex { $0.kind == .fileTray })
        drag.draggingLocation = try copy.event(.leftMouseDragged, index: tray).locationInWindow
        XCTAssertEqual(icons.draggingUpdated(drag), [])
        XCTAssertFalse(icons.performDragOperation(drag))
        icons.draggingEnded(drag)
        drag.draggingSequenceNumber += 1
        XCTAssertEqual(icons.draggingEntered(drag), .copy)
        icons.draggingEnded(drag)
        sets.select(group)
        XCTAssertFalse(hover())
        NSApp.sendAction(action, to: icons, from: row)
        let fresh = try XCTUnwrap(icons.folderCheck(for: icons.items[index]))
        XCTAssertTrue(fresh())
        copy.host.copiesHidden = true
        XCTAssertFalse(fresh())
        XCTAssertNil(icons.menu(for: try copy.event(.rightMouseDown, index: index)))
        XCTAssertTrue(icons.fileTray.tray.store.items.isEmpty)
    }
}
