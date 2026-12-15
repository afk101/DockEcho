import AppKit
import XCTest
@testable import DockEcho

@MainActor
final class DockPlacementTests: XCTestCase {
    private let suite = UUID().uuidString
    private lazy var defaults = UserDefaults(suiteName: suite)!
    private let edges: [DockOrientation] = [.bottom, .left, .right]

    override func tearDown() {
        MainActor.assumeIsolated { defaults.removePersistentDomain(forName: suite) }
    }

    private func read(_ record: [String: Any]) throws -> DisplayPreferences {
        let key = UUID().uuidString
        let data = try PropertyListSerialization.data(fromPropertyList: record, format: .binary, options: 0)
        defaults.set(data, forKey: DisplayPreferenceConstants.keyPrefix + key)
        let profile = DisplayPreferences.load(for: key, defaults: defaults)
        XCTAssertEqual(defaults.data(forKey: DisplayPreferenceConstants.keyPrefix + key), data)
        return profile
    }

    private func drawn(_ window: DockWindow) throws -> NSRect {
        let root = try XCTUnwrap(window.contentView as? DockRootView)
        root.layoutSubtreeIfNeeded()
        let view = try XCTUnwrap(root.subviews.first { $0 is DockShelfView })
        return window.convertToScreen(view.convert(view.bounds, to: nil))
    }

    func testMissingAndInvalidFieldsFallBackSeparatelyWithoutRewriting() throws {
        let old = try read(["orientation": "right", "autohide": true])
        XCTAssertEqual(old, DisplayPreferences(orientation: .right, autohide: true))
        for bad: Any in [true, "8", 3.5, -1, 17] {
            let profile = try read(["alignment": "end", "edgeDistance": bad, "tileSize": 52])
            XCTAssertEqual(profile, DisplayPreferences(alignment: .end, edgeDistance: 4, tileSize: 52))
        }
        let invalid = try read(["alignment": "bottom", "edgeDistance": 0, "isEnabled": false])
        XCTAssertEqual(invalid, DisplayPreferences(isEnabled: false, alignment: .center, edgeDistance: 0))
    }

    func testSameInputPlacesThePaintedShelfNotTheTransparentPanel() throws {
        _ = NSApplication.shared
        let frame = NSRect(x: -1260, y: -340, width: 1040, height: 800)
        let screen = SampleScreen(0xBA42, frame)
        let window = DockWindow(defaults: defaults)
        defer { window.close() }
        for (edge, alignment, distance) in [("bottom", "start", 0), ("right", "end", 16), ("left", "start", 4)] {
            let profile = try read(["orientation": edge, "alignment": alignment, "edgeDistance": distance])
            window.update(items: DockPreviewSample.items, settings: profile.applying(to: DockSettings(magnification: true)),
                          on: screen, hideOnOverlap: true)
            let shelf = try drawn(window)
            XCTAssertEqual(window.overlapShelf, ScreenGeometry.quartz(fromCocoa: shelf))
            XCTAssertNil(window.reservation)
            switch edge {
            case "bottom":
                XCTAssertEqual(shelf.minX, frame.minX)
                XCTAssertEqual(shelf.minY, frame.minY)
            case "right":
                XCTAssertEqual(shelf.minY, frame.minY)
                XCTAssertEqual(shelf.maxX, frame.maxX - 16, accuracy: 0.001)
            default:
                XCTAssertEqual(shelf.maxY, frame.maxY)
                XCTAssertEqual(shelf.minX, frame.minX + 4)
            }
        }
    }

    func testUsableExtentKeepsMenuBarAndPageButtonsClearEvenAtNegativeOrigins() throws {
        let screen = NSRect(x: -900, y: -240, width: 670, height: 754)
        let visible = NSRect(x: -890, y: -220, width: 630, height: 700)
        let items = Array(repeating: DockPreviewSample.front, count: 80)
        for edge in edges {
            let placement = DockPlacement(screen: screen, visible: visible, edge: edge, coversNative: false)
            let request = DockSettings(magnification: true, orientation: edge, alignment: .end, edgeDistance: 16)
            let metrics = DockMetrics(settings: placement.fitted(request, items: items))
            let panel = placement.panel(metrics, items: items)
            XCTAssertTrue(screen.contains(panel))
            XCTAssertEqual(edge.length(of: panel), edge.length(of: visible))
            XCTAssertEqual(edge == .bottom ? panel.minX : panel.maxY,
                           edge == .bottom ? visible.minX : visible.maxY)
            let pages = DockPages(items, metrics: metrics, available: placement.available)
            XCTAssertGreaterThan(pages.ranges.count, 1)
            XCTAssertEqual(pages.ranges.flatMap { $0 }, Array(items.indices))
            let space = placement.available - DockPaging.length
            for range in pages.ranges {
                let page = Array(items[range])
                for pointer in [0, space / 2, space] {
                    let cells = metrics.layout(page, length: space, depth: metrics.thickness,
                                               pointer: pointer, hover: 1, centerTiles: true)
                    let first = try XCTUnwrap(cells.first), last = try XCTUnwrap(cells.last)
                    XCTAssertGreaterThanOrEqual(first.center - first.size / 2, metrics.spacing / 2 - 0.001)
                    XCTAssertLessThanOrEqual(last.center + last.size / 2, space - metrics.spacing / 2 + 0.001)
                }
            }
        }
    }

    func testFullMagnificationNeverSlidesADifferentTileUnderAStationaryPointer() {
        let items = DockPreviewSample.items
        for alignment in DockAlignment.allCases {
            let metrics = DockMetrics(settings: DockSettings(magnification: true, alignment: alignment))
            let length = metrics.windowLength(items)
            let resting = metrics.layout(items, length: length, depth: metrics.thickness,
                                         pointer: 0, hover: 0, centerTiles: false)
            for index in items.indices {
                let pointer = resting[index].center
                let large = metrics.layout(items, length: length, depth: metrics.thickness,
                                           pointer: pointer, hover: 1, centerTiles: false)
                XCTAssertEqual(large[index].size, 128, accuracy: 0.001)
                XCTAssertLessThan(abs(large[index].center - pointer), large[index].size / 2)
                for cell in large {
                    XCTAssertGreaterThanOrEqual(cell.center, cell.size / 2)
                    XCTAssertLessThanOrEqual(cell.center + cell.size / 2, length)
                }
            }
        }
    }

    func testPhysicalEdgeWakesButGapOnlyKeepsOpenAndNeverReceivesClicks() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let window = DockWindow(defaults: defaults)
        window.revealScreens = { [screen] } // 明确为外露边，不依赖测试机是否另接了屏幕。
        defer { window.close() }
        let icons = try XCTUnwrap((window.contentView as? DockRootView)?.icons)
        let now = Date()
        let away = NSPoint(x: screen.frame.midX, y: screen.frame.midY)
        for edge in edges {
            let items = [DockPreviewSample.front]
            var request = DockSettings(orientation: edge, alignment: .start, edgeDistance: 16, autohideDelay: 0)
            window.update(items: items, settings: request, on: screen)
            let shelf = try drawn(window)
            let thickness = edge == .bottom ? shelf.height : shelf.width
            XCTAssertEqual(try XCTUnwrap(window.reservation).inset, 16 + thickness, accuracy: 0.001)
            request.autohide = true
            window.update(items: items, settings: request, on: screen, style: DockStyle(reduceMotion: true))
            XCTAssertNil(window.reservation)
            func tick(_ point: NSPoint, _ seconds: Double) {
                window.autohideTick(mouse: point, now: now.addingTimeInterval(seconds))
                window.pointerTick(mouse: point)
            }
            func point(_ distance: CGFloat) -> NSPoint {
                switch edge {
                case .bottom: NSPoint(x: shelf.midX, y: screen.frame.minY + distance)
                case .left: NSPoint(x: screen.frame.minX + distance, y: shelf.midY)
                case .right: NSPoint(x: screen.frame.maxX - distance, y: shelf.midY)
                }
            }
            tick(point(8), 0)
            XCTAssertEqual(window.alphaValue, 0)
            tick(point(1), 0.1)
            tick(point(8), 0.2)
            tick(point(14), 0.8)
            XCTAssertEqual(window.alphaValue, 1)
            XCTAssertTrue(window.ignoresMouseEvents)
            tick(point(16 + thickness / 2), 1)
            XCTAssertFalse(window.ignoresMouseEvents)
            let menu = NSMenu()
            icons.menuWillOpen(menu)
            tick(away, 1.1)
            tick(away, 1.4)
            XCTAssertEqual(window.alphaValue, 1)
            icons.menuDidClose(menu)
            window.holdsPreview = { true }
            tick(away, 1.5)
            tick(away, 1.8)
            XCTAssertEqual(window.alphaValue, 1)
            window.holdsPreview = nil
            tick(away, 1.9)
            tick(away, 2.2)
            XCTAssertEqual(window.alphaValue, 0)
        }
    }

    func testNativeCoverRetainsOriginalGeometryAndSamplingRegion() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let key = ScreenGeometry.displayKey(screen)
        let dock = SampleDock(id: ScreenGeometry.displayID(screen))
        var shown = [DockWindow]()
        let host = DockController(realDock: dock, defaults: defaults, cover: dock) { shown.append($0) }
        host.connectedScreens = { [screen] }
        host.observeDisplayPreferences()
        defer { host.copiesHidden = true }
        defaults.set(true, forKey: "includePrimaryScreen")
        host.applyDockSnapshot(DockSettings(), items: [DockPreviewSample.front])
        dock.ready(true)
        let window = try XCTUnwrap(shown.first)
        let region = try XCTUnwrap(dock.requested)
        let original = try drawn(window)
        let profile = DisplayPreferences(alignment: .end, edgeDistance: 16)
        profile.save(for: key, defaults: defaults)
        XCTAssertEqual(DisplayPreferences.load(for: key, defaults: defaults), profile)
        XCTAssertEqual(shown.count, 1)
        XCTAssertEqual(dock.requested, region)
        XCTAssertNil(window.overlapShelf)
        XCTAssertEqual(window.iconLayout?.coversNative, true)
        XCTAssertEqual(window.iconLayout?.edgeDistance, 4)
        XCTAssertEqual(try drawn(window), original)
        XCTAssertEqual(original.midX, screen.frame.midX, accuracy: 0.51)
        XCTAssertEqual(original.minY, screen.frame.minY + 4)
    }

    func testMovingShelfRetiresAnActiveDropAndRejectsStaleOverlapSamples() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let window = DockWindow(defaults: defaults)
        let drag = FileDrag()
        defer { window.close(); drag.draggingPasteboard.releaseGlobally() }
        let icons = try XCTUnwrap((window.contentView as? DockRootView)?.icons)
        let finder = DockItem(id: TrashMenuConstants.finderID, url: TrashMenuConstants.finderURL,
                              name: "Finder", isRunning: true, kind: .app)
        func move(_ alignment: DockAlignment, _ distance: Int) throws -> NSPoint {
            let settings = DockSettings(alignment: alignment, edgeDistance: distance)
            window.update(items: [finder], settings: settings, on: screen, style: DockStyle(reduceMotion: true),
                          hideOnOverlap: true, resizingIcons: true)
            let tile = try XCTUnwrap(icons.visibleAppFrame(at: 0))
            return window.convertPoint(fromScreen: NSPoint(x: tile.midX, y: tile.midY))
        }
        drag.draggingDestinationWindow = window
        drag.draggingLocation = try move(.start, 0)
        let old = try XCTUnwrap(window.overlapShelf)
        XCTAssertTrue(drag.draggingPasteboard.writeObjects([FileManager.default.temporaryDirectory as NSURL]))
        XCTAssertEqual(icons.draggingEntered(drag), .copy)
        drag.draggingLocation = try move(.end, 16)
        XCTAssertFalse(icons.holdsShelfOpen)
        XCTAssertEqual(icons.draggingUpdated(drag), [])
        icons.draggingEnded(drag)
        let current = try XCTUnwrap(window.overlapShelf)
        XCTAssertNotEqual(old, current)
        XCTAssertEqual(current, ScreenGeometry.quartz(fromCocoa: try drawn(window)))
        let now = Date()
        for delay in [0.0, 0.3, 0.6] {
            let time = now.addingTimeInterval(delay)
            window.receiveOverlap(true, for: old, started: time, now: time)
            window.autohideTick(mouse: NSPoint(x: screen.frame.midX, y: screen.frame.midY), now: time)
        }
        XCTAssertEqual(window.alphaValue, 1)
        XCTAssertNil(window.reservation)
    }
}
