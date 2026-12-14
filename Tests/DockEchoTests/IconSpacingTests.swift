import AppKit
import XCTest
@testable import DockEcho

@MainActor
final class IconSpacingTests: XCTestCase {
    private let suite = UUID().uuidString
    private lazy var defaults = UserDefaults(suiteName: suite)!
    private let edges: [DockOrientation] = [.bottom, .left, .right]

    override func tearDown() {
        MainActor.assumeIsolated { defaults.removePersistentDomain(forName: suite) }
    }

    private func tiles(_ count: Int) -> [DockItem] {
        (0..<count).map { DockItem(id: "tile-\($0)", url: TrashMenuConstants.finderURL,
                                   name: "Tile \($0)", isRunning: true, kind: .app) }
    }

    private func event(_ type: NSEvent.EventType, in window: DockWindow, at point: NSPoint) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }

    func testBothEndsOf44TilesAreVisibleAndClickableOn1080Points() throws {
        _ = NSApplication.shared
        let items = tiles(44)
        for edge in edges {
            let screen = SampleScreen(0xBA09, NSRect(x: 4000, y: 0, width: 1080, height: 1080))
            let window = DockWindow(defaults: defaults)
            defer { window.close() }
            let request = DockSettings(tileSize: 64, orientation: edge)
            window.update(items: items, settings: request, on: screen)
            let root = try XCTUnwrap(window.contentView as? DockRootView)
            root.layoutSubtreeIfNeeded()
            let icons = root.icons
            XCTAssertEqual(icons.items, items)
            XCTAssertEqual(icons.metrics.base, 21)
            XCTAssertEqual(icons.metrics.baseLayout(items).total, 1043.7, accuracy: 0.001)
            let frames = try XCTUnwrap(icons.layer?.sublayers?.filter { $0.contents != nil }.map(\.frame))
            XCTAssertEqual(frames.count, items.count)
            var opened: [String] = []
            icons.mouseShortcuts.actions = MouseActions()
            icons.mouseShortcuts.actions.activate = { item, _ in opened.append(item.id) }
            for index in [0, 43] {
                let frame = frames[index]
                XCTAssertTrue(icons.bounds.contains(frame), "\(edge): \(frame)")
                let point = icons.convert(NSPoint(x: frame.midX, y: frame.midY), to: nil)
                let mouse = window.convertPoint(toScreen: point)
                window.pointerTick(mouse: mouse)
                guard screen.frame.contains(mouse), !window.ignoresMouseEvents else {
                    XCTFail("Unreachable: \(edge) \(index)"); continue
                }
                icons.mouseDown(with: try event(.leftMouseDown, in: window, at: point))
                icons.mouseUp(with: try event(.leftMouseUp, in: window, at: point))
            }
            XCTAssertEqual(opened, ["tile-0", "tile-43"])
        }
    }

    func testPreservesOldGeometryUntilItWouldOverflowAndNeverUndershootsTheMinimum() {
        let standard = DockMetrics(settings: DockSettings())
        XCTAssertEqual(standard.spacing, 7.68, accuracy: 0.001)
        XCTAssertEqual(standard.baseLayout(tiles(3)).total, 241.92, accuracy: 0.001)
        for count in [1, 8, 24, 44, 60, 200] {
            let items = tiles(count)
            for length: CGFloat in [15, 240, 400, 1080, 1200, 1728] {
                for size: CGFloat in [16, 17, 22.5, 24, 25, 64, 127] {
                    for mode in DockIconSpacing.allCases {
                        let request = DockSettings(tileSize: size, iconSpacing: mode, magnification: true)
                        let result = DockMetrics.fitted(request, items: items, available: length)
                        let metrics = DockMetrics(settings: result)
                        XCTAssertTrue((16...size).contains(metrics.base))
                        XCTAssertEqual(metrics.maxScale, min(3, 128 / metrics.base))
                        XCTAssertGreaterThanOrEqual(metrics.spacing, 2)
                        if metrics.shelfLength(items) > length { XCTAssertEqual(metrics.base, 16) }
                        if mode == .standard {
                            var legacy = size
                            while legacy > 24 && (CGFloat(count) * legacy + CGFloat(count - 1) * legacy * 0.12
                                + 0.54 * legacy + 40 > length) { legacy -= 2 }
                            let width = CGFloat(count) * legacy + CGFloat(count - 1) * max(2, legacy * 0.12) + 0.54 * legacy
                            if width <= length { XCTAssertEqual(metrics.base, legacy) }
                        }
                    }
                }
            }
        }
    }

    func testExactlyFullShelfNeitherShrinksAgainNorReportsInsufficientSpace() throws {
        _ = NSApplication.shared
        // 34 × 18 + 33 × 2.16 + 2 × 4.86 = 693
        XCTAssertEqual(DockMetrics.fitted(DockSettings(), items: tiles(34), available: 693).tileSize, 18)
        // 73 × 16 + 72 × 2.88 + 2 × 4.32 = 1384
        let window = DockWindow(defaults: defaults)
        defer { window.close() }
        for length: CGFloat in [1384, 1383] {
            let screen = SampleScreen(0xBA09, NSRect(x: 4000, y: 0, width: length, height: 800))
            window.update(items: tiles(73), settings: DockSettings(iconSpacing: .loose), on: screen)
            let root = try XCTUnwrap(window.contentView as? DockRootView)
            root.layoutSubtreeIfNeeded()
            // 1383 点只需收窄非交互留白。仍要有 73 个可点的完整图标。
            XCTAssertEqual(root.icons.metrics.overflows(root.icons.items, available: length), length < 1384)
            XCTAssertEqual(window.iconLayout?.overflows, false)
            XCTAssertEqual((0..<73).compactMap { root.icons.visibleAppFrame(at: $0) }.count, 73)
        }
    }

    func testPageCannotChangeWhileTrackingAndDragCannotRetargetAfterReflow() throws {
        _ = NSApplication.shared
        let window = DockWindow(defaults: defaults)
        let drag = FileDrag()
        defer { window.close(); drag.draggingPasteboard.releaseGlobally() }
        let screen = SampleScreen(28, NSRect(x: 0, y: 0, width: 121, height: 240))
        let finder = DockItem(id: TrashMenuConstants.finderID, url: TrashMenuConstants.finderURL,
                              name: "Finder", isRunning: true, kind: .app)
        var list = Array(repeating: finder, count: 12)
        window.update(items: list, settings: DockSettings(), on: screen)
        window.contentView?.layoutSubtreeIfNeeded()
        let icons = try XCTUnwrap((window.contentView as? DockRootView)?.icons)
        let rect = try XCTUnwrap(icons.visibleAppFrame(at: 0))
        let p = window.convertPoint(fromScreen: NSPoint(x: rect.midX, y: rect.midY))
        let menu = try XCTUnwrap(icons.menu(for: event(.rightMouseDown, in: window, at: p)))
        icons.menuWillOpen(menu)
        icons.turnPage(to: 1)
        XCTAssertEqual(icons.page, 0)
        icons.menuDidClose(menu)
        icons.mouseDown(with: try event(.leftMouseDown, in: window, at: p))
        icons.turnPage(to: 1)
        XCTAssertEqual(icons.page, 0)
        icons.mouseShortcuts.cancel()
        icons.turnPage(to: 1)
        XCTAssertEqual(icons.page, 1)
        XCTAssertTrue(menu.items.isEmpty)
        drag.draggingLocation = p
        drag.draggingDestinationWindow = window
        XCTAssertTrue(drag.draggingPasteboard.writeObjects([FileManager.default.temporaryDirectory as NSURL]))
        XCTAssertEqual(icons.draggingEntered(drag), .copy)
        icons.turnPage(to: 2)
        XCTAssertEqual(icons.page, 1)
        list[icons.pageRange.lowerBound] = DockItem(id: "trash", url: finder.url, name: "Trash", isRunning: false, kind: .trash)
        window.update(items: list, settings: DockSettings(), on: screen)
        XCTAssertEqual(icons.draggingUpdated(drag), [])
        icons.draggingEnded(drag)
    }

    func testOnlyChangedCopyRefitsAndOnlyCurrentLayoutIsReported() throws {
        _ = NSApplication.shared
        let main = try XCTUnwrap(NSScreen.screens.first)
        let dock = SampleDock(id: ScreenGeometry.displayID(main))
        let left = SampleScreen(0xBA01, NSRect(x: -1080, y: 0, width: 1080, height: 800))
        let right = SampleScreen(0xBA02, left.frame.offsetBy(dx: 5000, dy: 0))
        let a = DisplayChoice(id: UUID().uuidString, name: "Studio", frame: left.frame)
        let b = DisplayChoice(id: UUID().uuidString, name: "Studio", frame: right.frame)
        var copies = [CGDirectDisplayID: DockWindow]()
        let host = DockController(realDock: dock, defaults: defaults, cover: dock) { copies[$0.displayID] = $0 }
        host.connectedScreens = { [main, left, right] }
        host.displayKey = { $0 === left ? a.id : $0 === right ? b.id : "main" }
        host.observeDisplayPreferences()
        defer { host.copiesHidden = true }
        let page = DisplaySettingsModel(defaults: defaults, displays: [a, b])
        let archive = PortableSetting.snapshot(defaults)
        let long = tiles(44)
        let system = DockSettings(tileSize: 48)
        host.applyDockSnapshot(system, items: long)
        let copy = try XCTUnwrap(copies[left.number])
        let other = try XCTUnwrap(copies[right.number]?.contentView as? DockRootView)
        let icons = try XCTUnwrap((copy.contentView as? DockRootView)?.icons)
        let edit = page.edit(a)
        edit.tileSize.wrappedValue = 64
        XCTAssertEqual(host.iconLayout(for: a)?.size, 21)
        let layers = other.icons.layer?.sublayers
        edit.iconSpacing.wrappedValue = .compact
        XCTAssertEqual(host.iconLayout(for: a)?.size, 22)
        XCTAssertEqual(icons.metrics.spacing, 2)
        XCTAssertEqual(other.icons.layer?.sublayers, layers)
        let fittedLayers = icons.layer?.sublayers
        edit.tileSize.wrappedValue = 96
        XCTAssertEqual(icons.layer?.sublayers, fittedLayers)
        edit.tileSize.wrappedValue = 64
        page.select(b)
        page.edit(b).iconSpacing.wrappedValue = .loose
        XCTAssertEqual(host.iconLayout(for: b)?.size, 20)
        XCTAssertEqual(other.icons.metrics.spacing, 3.6, accuracy: 0.001)
        XCTAssertEqual(icons.layer?.sublayers, fittedLayers)
        XCTAssertEqual(host.settings, system)
        XCTAssertNil(host.countRefresh)
        XCTAssertNil(host.iconLayout(for: DisplayChoice(id: a.id, name: a.name, frame: b.frame)))
        let saved = defaults.persistentDomain(forName: suite) as NSDictionary?
        host.applyDockSnapshot(system, items: tiles(4))
        XCTAssertEqual(host.iconLayout(for: a)?.size, 64)
        XCTAssertEqual(host.iconLayout(for: b)?.size, 48)
        let apps = ToolApplications()
        defer { apps.clean() }
        let fixture = try apps.make("Paging")
        let overflow = (0..<80).map { i in
            DockItem(id: "example.synthetic", url: fixture, name: "App \(i)", isRunning: false, kind: .app)
        }
        host.applyDockSnapshot(system, items: overflow)
        let result = try XCTUnwrap(host.iconLayout(for: a))
        XCTAssertEqual(result.size, 16)
        XCTAssertTrue(result.overflows)
        XCTAssertEqual(icons.items, overflow)
        copy.contentView?.layoutSubtreeIfNeeded()
        XCTAssertEqual(result.pageCount, 2)
        var visits = [String]()
        for page in 0..<result.pageCount {
            if page > 0 {
                let next = try XCTUnwrap(icons.pageControls.subviews.compactMap { $0 as? NSButton }.first { $0.tag == 1 })
                XCTAssertEqual(next.accessibilityRole(), .button)
                XCTAssertTrue(next.accessibilityPerformPress())
                XCTAssertFalse(next.accessibilityPerformPress())
            }
            let visible = try XCTUnwrap(icons.layer?.sublayers?.filter { $0.contents != nil })
            XCTAssertEqual(visible.count, icons.pageRange.count)
            for tile in visible {
                XCTAssertTrue(icons.visibleRect.contains(tile.frame))
                let p = icons.convert(NSPoint(x: tile.frame.midX, y: tile.frame.midY), to: nil)
                let menu = icons.menu(for: try event(.rightMouseDown, in: copy, at: p))
                visits.append(try XCTUnwrap(menu?.items.first?.title))
            }
        }
        XCTAssertEqual(visits, overflow.map(\.name))
        XCTAssertEqual(other.icons.page, 0)
        host.applyDockSnapshot(system, items: long)
        XCTAssertEqual(host.iconLayout(for: a)?.overflows, false)
        XCTAssertEqual(host.iconLayout(for: a)?.size, 22)
        page.refresh([a])
        page.refresh([b, a])
        edit.iconSpacing.wrappedValue = .standard
        XCTAssertEqual(defaults.persistentDomain(forName: suite) as NSDictionary?, saved)
        XCTAssertEqual(PortableSetting.snapshot(defaults), archive)
        host.copiesHidden = true
        XCTAssertNil(host.iconLayout(for: a))
        page.edit(b).iconSpacing.wrappedValue = .standard
        XCTAssertNil(host.iconLayout(for: b))
        XCTAssertNil(defaults.object(forKey: DisplayPreferenceConstants.keyPrefix + b.id))
        XCTAssertEqual(DisplayPreferences.load(for: a.id, defaults: defaults),
                       DisplayPreferences(tileSize: 64, iconSpacing: .compact))
    }

    func testActualSizeNotifiesOnlyWhenAccessoryChangesTheFit() throws {
        _ = NSApplication.shared
        let main = try XCTUnwrap(NSScreen.screens.first)
        let dock = SampleDock(id: ScreenGeometry.displayID(main))
        let screen = SampleScreen(0xBA09, NSRect(x: 4000, y: 0, width: 1080, height: 800))
        let display = DisplayChoice(id: UUID().uuidString, name: "Studio", frame: screen.frame)
        let host = DockController(realDock: dock, defaults: defaults, cover: dock) { _ in }
        host.connectedScreens = { [main, screen] }
        host.displayKey = { $0 === screen ? display.id : "main" }
        defer { host.copiesHidden = true }
        let trash = DockItem(id: "trash", url: TrashMenuConstants.finderURL, name: "Trash", isRunning: false, kind: .trash)
        host.applyDockSnapshot(DockSettings(), items: tiles(44) + [trash])
        XCTAssertEqual(host.iconLayout(for: display)?.size, 21)
        var changes = 0
        let observer = host.objectWillChange.sink { changes += 1 }
        defer { observer.cancel() }
        defaults.set(true, forKey: FileTrayConstants.enabledKey)
        host.refreshAccessoryItems()
        XCTAssertEqual(host.iconLayout(for: display)?.size, 20)
        host.refreshAccessoryItems()
        XCTAssertEqual(changes, 1)
        defaults.removeObject(forKey: FileTrayConstants.enabledKey)
        host.refreshAccessoryItems()
        XCTAssertEqual(host.iconLayout(for: display)?.size, 21)
        XCTAssertEqual(changes, 2)
        XCTAssertEqual(host.settings.tileSize, 64)
    }

    func testMixedShelfUsesPaintedSpacingForHoverClicksMenusAndDropOnEachEdge() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let notes = URL(fileURLWithPath: "/System/Applications/Notes.app")
        let folder = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        func entry(_ url: URL) -> [String: Any] {
            ["tile-data": ["file-data": ["_CFURLString": url.absoluteString]]]
        }
        let items = DockModel.items(settings: DockSettings(), urls: [],
                                    runningIDs: [TrashMenuConstants.finderID, DockModel.appID(for: notes)],
                                    defaults: defaults) { key in
            switch key {
            case "persistent-apps": return [entry(notes), ["tile-type": "spacer-tile"]]
            case "persistent-others": return [entry(folder)]
            default: return []
            }
        }
        XCTAssertEqual(items.map(\.kind), [.app, .app, .spacer, .separator, .folder, .trash])
        let drag = FileDrag()
        defer { drag.draggingPasteboard.releaseGlobally() }
        drag.draggingSourceOperationMask = .copy
        XCTAssertTrue(drag.draggingPasteboard.writeObjects([folder as NSURL]))
        for edge in edges {
            for (mode, gap) in [(DockIconSpacing.compact, 3.84), (.standard, 5.76), (.loose, 8.64)] {
                let window = DockWindow(defaults: defaults)
                defer { window.close() }
                let request = DockSettings(tileSize: 48, iconSpacing: mode, orientation: edge,
                                           autohide: true, autohideDelay: 0)
                window.update(items: items, settings: request, on: screen, centerTiles: true,
                              style: DockStyle(reduceMotion: true))
                let root = try XCTUnwrap(window.contentView as? DockRootView)
                root.layoutSubtreeIfNeeded()
                let icons = root.icons, metrics = icons.metrics, vertical = edge != .bottom
                let shelf = metrics.baseLayout(items)
                XCTAssertEqual(metrics.spacing, gap, accuracy: 0.001)
                XCTAssertEqual(window.alphaValue, 0)
                // 同一份真实模型放到窄边，空位与分隔符按各自宽度参与拟合，不能当六个等宽图标算。
                let narrow = DockMetrics.fitted(request, items: items, available: 110)
                XCTAssertEqual(narrow.tileSize, mode == .loose ? 17 : 18)
                XCTAssertFalse(DockMetrics(settings: narrow).overflows(items, available: 110))
                let f = screen.frame
                let edgePoint = vertical ? NSPoint(x: edge == .left ? f.minX + 1 : f.maxX - 1, y: f.midY)
                    : NSPoint(x: f.midX, y: f.minY + 1)
                window.autohideTick(mouse: edgePoint)
                XCTAssertEqual(window.alphaValue, 1)
                XCTAssertNil(window.reservation)
                let frames = try XCTUnwrap(icons.layer?.sublayers?.filter { $0.contents != nil }.map(\.frame))
                XCTAssertEqual(vertical ? frames[0].minY - frames[1].maxY : frames[1].minX - frames[0].maxX,
                               gap, accuracy: 0.001)
                let line = try XCTUnwrap(icons.layer?.sublayers?.first {
                    vertical ? $0.frame.height == 1 : $0.frame.width == 1
                })
                let start = ((vertical ? icons.bounds.height : icons.bounds.width) - shelf.total) / 2
                XCTAssertEqual(vertical ? icons.bounds.height - line.frame.midY : line.frame.midX,
                               start + shelf.centers[3], accuracy: 0.001)
                var opened: [String] = [], dropped: [String] = [], hover: DockHover?
                window.onHover = { hover = $0 }
                icons.mouseShortcuts.actions = MouseActions()
                icons.mouseShortcuts.actions.activate = { item, _ in opened.append(item.id) }
                icons.openDroppedFiles = { _, target in dropped.append(target.identifier) }
                drag.draggingDestinationWindow = window
                let boundary = (shelf.centers[0] + shelf.centers[1]) / 2
                for (index, x) in [(0, boundary - 0.1), (1, boundary + 0.1), (2, shelf.centers[2]), (3, shelf.centers[3])] {
                    let p = vertical ? NSPoint(x: frames[0].midX, y: icons.bounds.height - start - x)
                        : NSPoint(x: start + x, y: frames[0].midY)
                    let location = icons.convert(p, to: nil)
                    let point = window.convertPoint(toScreen: location)
                    window.pointerTick(mouse: point)
                    XCTAssertFalse(window.ignoresMouseEvents)
                    icons.mouseMoved(with: try event(.mouseMoved, in: window, at: location))
                    icons.mouseDown(with: try event(.leftMouseDown, in: window, at: location))
                    icons.mouseUp(with: try event(.leftMouseUp, in: window, at: location))
                    let menu = icons.menu(for: try event(.rightMouseDown, in: window, at: location))
                    drag.draggingLocation = location
                    let operation = icons.draggingEntered(drag)
                    if index < 2 {
                        guard case .app(let target) = hover else { return XCTFail("Missing hover") }
                        XCTAssertEqual(target.bundleID, items[index].id)
                        XCTAssertTrue(try XCTUnwrap(target.hitArea).contains(point))
                        let frame = window.convertToScreen(icons.convert(frames[index], to: nil))
                        XCTAssertEqual(vertical ? target.anchor.midY : target.anchor.midX,
                                       vertical ? frame.midY : frame.midX, accuracy: 0.001)
                        XCTAssertEqual(menu?.items.first?.title, items[index].name)
                        XCTAssertEqual(operation, .copy)
                        XCTAssertTrue(icons.performDragOperation(drag))
                    } else {
                        guard case .away = hover else { return XCTFail("Hovered a blank slot") }
                        XCTAssertNil(menu)
                        XCTAssertTrue(operation.isEmpty)
                        XCTAssertFalse(icons.performDragOperation(drag))
                    }
                }
                XCTAssertEqual(opened, items.prefix(2).map(\.id))
                XCTAssertEqual(dropped, opened)
                let now = Date(), away = NSPoint(x: f.midX, y: f.midY)
                window.autohideTick(mouse: away, now: now)
                window.autohideTick(mouse: away, now: now.addingTimeInterval(1))
                XCTAssertEqual(window.alphaValue, 0)
            }
        }
    }
}
