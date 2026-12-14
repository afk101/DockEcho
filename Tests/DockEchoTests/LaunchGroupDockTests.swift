import AppKit
import XCTest
@testable import DockEcho

@MainActor
final class LaunchGroupDockTests: XCTestCase {
    func testAccessoryFollowsBothSwitchesAndSurvivesShelfAndRunningProjection() throws {
        let f = try OverlapFixture(), files = try TrayCopyFixture(), apps = ToolApplications()
        defer { f.close(); apps.clean() }
        let fixed = try apps.make("工具", identifier: "test.fixed")
        let running = try apps.make("另屏", identifier: "test.running")
        var builds = 0
        f.host.buildItems = { settings, _, defaults, group in
            builds += 1
            return DockModel.items(settings: settings, urls: [running], runningIDs: ["test.running"],
                                   defaults: defaults, fixed: group) { _ in [] }
        }
        f.host.applyDockSnapshot(DockSettings())
        let window = try XCTUnwrap(f.copies[ScreenGeometry.displayID(f.main)])
        func entries() -> [DockItem] { window.items.filter { $0.id == "DockEcho.LaunchGroups" } }
        XCTAssertTrue(entries().isEmpty)
        let sets = f.host.panels.pinSets
        sets.setEnabled(true)
        sets.create()
        let id = try XCTUnwrap(sets.active?.id)
        sets.add(fixed, to: id)
        f.save(DisplayPreferences(pinSetID: id, hidesRunningApps: true, excludedRunningAppIDs: ["test.running"]), f.main)
        sets.select(nil)
        f.defaults.set(true, forKey: LaunchGroupDock.enabledKey)
        f.host.refreshAccessoryItems()
        XCTAssertTrue(entries().isEmpty)
        let before = builds
        f.defaults.set(true, forKey: LaunchGroupDefaults.enabledKey)
        f.host.refreshAccessoryItems()
        let entry = try XCTUnwrap(entries().first)
        XCTAssertEqual(entry.name, "项目启动组")
        XCTAssertTrue(entry.isTile)
        XCTAssertFalse(entry.isRunning || entry.runningOnly)
        XCTAssertNil(entry.pin)
        let shelf = try ShelfFolder(files.folder("常用"))
        XCTAssertTrue(ShelfFolders(enabled: true, folders: [shelf]).save(replacing: ShelfFolders(), in: f.defaults))
        XCTAssertEqual(window.items.suffix(3).map(\.name), ["常用", "项目启动组", "Trash"])
        f.defaults.set(true, forKey: WindowPinDefaults.enabled)
        f.defaults.set(true, forKey: FileTrayConstants.enabledKey)
        f.host.refreshAccessoryItems()
        f.host.refreshAccessoryItems()
        XCTAssertEqual(window.items.suffix(5).map(\.name), ["常用", "项目启动组", "固定窗口", "文件暂存", "Trash"])
        XCTAssertFalse(window.items.contains(where: \.runningOnly))
        XCTAssertEqual(entries().count, 1)
        let other = try XCTUnwrap(f.copies[ScreenGeometry.displayID(f.left)])
        XCTAssertTrue(other.items.contains(entry))
        XCTAssertTrue(other.items.contains(where: \.runningOnly))
        var launched = [URL]()
        f.host.activateItem = { item, _ in launched.append(item.url) }
        for slot in 0...3 { f.host.activatePin(at: slot, on: window.displayID) }
        XCTAssertEqual(launched, [fixed])
        f.defaults.set(false, forKey: LaunchGroupDock.enabledKey)
        f.host.refreshAccessoryItems()
        XCTAssertTrue(entries().isEmpty)
        XCTAssertFalse(other.items.contains(entry))
        XCTAssertEqual(window.items.suffix(3).map(\.kind), [.windowPins, .fileTray, .trash])
        XCTAssertEqual(builds, before)
    }
}

extension LaunchGroupDockTests {
    private func event(_ type: NSEvent.EventType, in window: DockWindow) throws -> NSEvent {
        let root = try XCTUnwrap(window.contentView as? DockRootView)
        root.layoutSubtreeIfNeeded()
        let icons = root.icons
        let tiles = icons.items.filter(\.isTile)
        let index = try XCTUnwrap(tiles.firstIndex { $0.kind == .launchGroups })
        let layers = try XCTUnwrap(icons.layer?.sublayers).filter { $0.contents != nil }
        XCTAssertEqual(tiles.count, layers.count)
        let rect = layers[index].frame
        XCTAssertTrue(icons.bounds.contains(rect))
        let point = icons.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
        return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }

    func testActualTileOnEachEdgeRoutesOnlyToSharedPanelAndDeclinesDrops() throws {
        _ = NSApplication.shared
        let files = try TrayCopyFixture()
        let defaults = files.defaults
        defaults.set(true, forKey: LaunchGroupDefaults.enabledKey)
        defaults.set(true, forKey: LaunchGroupDock.enabledKey)
        defaults.set(true, forKey: FileTrayConstants.openWithDropKey)
        let copy = try PinSetCopy(PinSetStore(defaults: defaults), systemPin: TrashMenuConstants.finderURL, running: [])
        defer { copy.host.copiesHidden = true }
        let panels = copy.host.panels
        let store = panels.launchGroups
        store.create()
        let first = try XCTUnwrap(store.selected?.id)
        store.rename(first, to: "交付")
        try store.add(LaunchTarget(.folder, url: files.folder("草图")), to: first)
        store.create()
        let second = try XCTUnwrap(store.selected?.id)
        store.rename(second, to: "复盘")
        var presented = [NSPanel]()
        panels.launchPanel = LaunchGroupPanel(store: store) { presented.append($0) }
        defer { panels.launchPanel.close() }
        let icons = copy.icons, window = copy.window
        let drag = FileDrag()
        drag.draggingDestinationWindow = window
        defer { drag.draggingPasteboard.releaseGlobally() }
        XCTAssertTrue(drag.draggingPasteboard.writeObjects([files.root as NSURL]))
        icons.openDroppedFiles = { _, _ in XCTFail("drop") }
        for screen in NSScreen.screens {
            for edge in [DockOrientation.bottom, .left, .right] {
                window.update(items: copy.system, settings: DockSettings(magnification: true, orientation: edge),
                              on: screen, style: DockStyle(reduceMotion: true))
                XCTAssertFalse(icons.metrics.settings.magnification)
                let down = try event(.leftMouseDown, in: window)
                drag.draggingLocation = down.locationInWindow
                XCTAssertTrue(icons.draggingEntered(drag).isEmpty)
                XCTAssertFalse(icons.performDragOperation(drag))
                defaults.removeObject(forKey: LaunchGroupDock.targetKey)
                let count = presented.count
                icons.mouseDown(with: down)
                icons.mouseUp(with: try event(.leftMouseUp, in: window))
                XCTAssertEqual(presented.count, count + 1)
                XCTAssertEqual(store.selected?.id, second)
                let panel = try XCTUnwrap(presented.last)
                let ui = LaunchGroupUI(window: panel)
                ui.settle()
                XCTAssertTrue(screen.visibleFrame.contains(panel.frame))
                defaults.set(first.uuidString, forKey: LaunchGroupDock.targetKey)
                icons.mouseDown(with: down)
                icons.mouseUp(with: try event(.leftMouseUp, in: window))
                ui.settle()
                XCTAssertEqual(store.selected?.id, first)
                XCTAssertTrue(ui.controls(NSButton.self).contains { $0.title == "打开这组" && $0.isEnabled })
                let menu = try XCTUnwrap(icons.menu(for: event(.rightMouseDown, in: window)))
                XCTAssertEqual(menu.items.map(\.title), ["在面板中换组…"])
                menu.performActionForItem(at: 0)
                XCTAssertEqual(presented.count, count + 3)
                XCTAssertTrue(presented.allSatisfy { $0 === panel })
                try ui.choose("复盘")
                XCTAssertEqual(store.selected?.id, second)
                XCTAssertEqual(defaults.string(forKey: LaunchGroupDock.targetKey), first.uuidString)
                XCTAssertTrue(store.status.isEmpty)
            }
        }
        store.select(first)
        store.delete(first)
        store.create()
        store.rename(try XCTUnwrap(store.selected?.id), to: "交付")
        store.select(second)
        XCTAssertFalse(panels.selectDockGroup())
        XCTAssertEqual(store.selected?.id, second)
        XCTAssertFalse(DockPanels(defaults: defaults).selectDockGroup())
        defaults.set("交付", forKey: LaunchGroupDock.targetKey)
        XCTAssertFalse(panels.selectDockGroup())
    }

    func testPresentationRetiresMenuAndMouseDownWithoutRestoringThePanel() throws {
        let f = try OverlapFixture()
        defer { f.close() }
        let host = f.host
        host.buildItems = { settings, _, defaults, _ in
            DockModel.items(settings: settings, urls: [], runningIDs: [], defaults: defaults) { _ in [] }
        }
        let settings = DockEchoSettings.isolated(f.defaults, privacy: f.privacy, controller: host)
        let app = settings.isolatedHost().app
        _ = app.startCommands()
        defer { app.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
        host.applyDockSnapshot(DockSettings())
        let window = try XCTUnwrap(f.copies[ScreenGeometry.displayID(f.main)])
        let icons = try XCTUnwrap((window.contentView as? DockRootView)?.icons)
        var presented = [NSPanel]()
        host.panels.launchPanel = LaunchGroupPanel(store: host.panels.launchGroups) { presented.append($0) }
        f.defaults.set(true, forKey: LaunchGroupDefaults.enabledKey)
        XCTAssertFalse(icons.items.contains { $0.kind == .launchGroups })
        f.defaults.set(true, forKey: LaunchGroupDock.enabledKey)
        let down = try event(.leftMouseDown, in: window)
        let up = try event(.leftMouseUp, in: window)
        icons.mouseDown(with: down)
        icons.mouseUp(with: up)
        let panel = try XCTUnwrap(presented.first)
        let menu = try XCTUnwrap(icons.menu(for: event(.rightMouseDown, in: window)))
        let row = try XCTUnwrap(menu.items.first)
        let action = try XCTUnwrap(row.action)
        icons.mouseDown(with: down)
        f.privacy.presentationProtected = true
        XCTAssertFalse(icons.items.contains { $0.kind == .launchGroups })
        XCTAssertNil(panel.contentView)
        XCTAssertTrue(menu.items.isEmpty)
        XCTAssertNil(row.target)
        XCTAssertNil(row.action)
        XCTAssertFalse(host.panels.selectDockGroup())
        f.privacy.presentationProtected = false
        XCTAssertTrue(icons.items.contains { $0.kind == .launchGroups })
        NSApp.sendAction(action, to: icons, from: row)
        icons.mouseUp(with: up)
        XCTAssertEqual(presented.count, 1)
        f.defaults.set(false, forKey: LaunchGroupDefaults.enabledKey)
        XCTAssertFalse(icons.items.contains { $0.kind == .launchGroups })
        XCTAssertTrue(f.defaults.bool(forKey: LaunchGroupDock.enabledKey))
    }
}
