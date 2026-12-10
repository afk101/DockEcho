import AppKit
import XCTest
@testable import DockEcho

final class CopyHoverSlotTests: XCTestCase {
    func testHoveredCopyRehitsOnlyTheFinalLayoutWithTheCurrentScreenPointer() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let url = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
        let before = ["Z", "A", "B"].map { DockItem(id: $0, url: url, name: $0, isRunning: true, kind: .app) }
        let after = Array(before.dropFirst())
        var settings = DockSettings()
        settings.tileSize = 48

        for orientation in [DockOrientation.bottom, .left, .right] {
            settings.orientation = orientation
            // First A stays under the pointer; then B moves underneath it; then it leaves
            // the shelf. The last two cases use a current pointer different from the last event.
            for (oldOffset, offset, depth, want) in [(-16, -16, 35, "A"), (16, 16, 35, "B"),
                                                      (-16, 16, 35, "B"), (-16, -16, 190, "-")] {
                var pointer = NSPoint.zero
                let window = DockWindow(mouseLocation: { pointer })
                var events = [DockHover]()
                window.onHover = { events.append($0) }
                window.update(items: before, settings: settings, on: screen, centerTiles: true)
                XCTAssertTrue(events.isEmpty, "An untouched copy must not steal another Dock's hover")
                let root = try XCTUnwrap(window.contentView as? DockRootView)
                root.layoutSubtreeIfNeeded()
                // A is the middle of the three centered, equal-width slots.
                func screenPoint(_ offset: Int, _ depth: Int) -> NSPoint {
                    let f = window.frame
                    switch orientation {
                    case .bottom: return NSPoint(x: f.midX + CGFloat(offset), y: f.minY + CGFloat(depth))
                    case .left: return NSPoint(x: f.minX + CGFloat(depth), y: f.midY - CGFloat(offset))
                    case .right: return NSPoint(x: f.maxX - CGFloat(depth), y: f.midY - CGFloat(offset))
                    }
                }
                pointer = screenPoint(oldOffset, 35)
                let move = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved,
                    location: window.convertPoint(fromScreen: pointer), modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
                root.icons.mouseMoved(with: move)
                guard case .app(let start) = events.last else { return XCTFail("No initial A") }
                XCTAssertEqual(start.bundleID, "A")
                events.removeAll()
                pointer = screenPoint(offset, depth)
                window.update(items: after, settings: settings, on: screen, centerTiles: true)
                root.layoutSubtreeIfNeeded()
                let context = "\(orientation), \(oldOffset)→\(offset) depth=\(depth)"
                XCTAssertEqual(events.count, 1, context)
                switch events.last {
                case .app(let target):
                    XCTAssertEqual(target.bundleID, want, context)
                    XCTAssertTrue(try XCTUnwrap(target.hitArea).contains(pointer), context)
                case .away: XCTAssertEqual(want, "-", context)
                default: XCTFail("Missing final target: " + context)
                }
                root.icons.resetHover()
            }
        }
    }

    func testShelfSlotsAndClickBoundsInAllOrientations() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let url = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
        let items = [("A", DockItem.Kind.app), ("B", .app), ("", .separator), ("", .spacer)].map {
            DockItem(id: $0.0, url: url, name: $0.0, isRunning: $0.1 == .app, kind: $0.1)
        }
        for orientation in [DockOrientation.bottom, .left, .right] {
            for large in [48, 49, 96] {
                var settings = DockSettings()
                settings.orientation = orientation
                settings.tileSize = 48
                settings.largeSize = CGFloat(large)
                settings.magnification = large != 48
                let dock = DockWindow()
                dock.update(items: items, settings: settings, on: screen)
                let root = try XCTUnwrap(dock.contentView as? DockRootView)
                root.layoutSubtreeIfNeeded()
                let m = root.icons.metrics, cells = m.baseLayout(items)
                let size = root.icons.bounds.size
                let start = ((orientation == .bottom ? size.width : size.height) - cells.total) / 2
                func event(_ main: CGFloat, depth: CGFloat) throws -> NSEvent {
                    let point: NSPoint
                    switch orientation {
                    case .bottom: point = NSPoint(x: start + main, y: depth)
                    case .left: point = NSPoint(x: depth, y: size.height - start - main)
                    case .right: point = NSPoint(x: size.width - depth, y: size.height - start - main)
                    }
                    return try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved,
                        location: root.icons.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                        windowNumber: dock.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
                }
                var last: DockHover?
                dock.onHover = { last = $0 }
                let center = m.iconEdge + m.base / 2
                let a = try event(cells.centers[0], depth: center)
                let b = try event(cells.centers[1], depth: center)
                let edge = try event(cells.centers[1], depth: m.shelfThickness - 2)
                let context = "\(orientation), magnification \(large)"
                root.icons.mouseMoved(with: a)
                root.icons.mouseMoved(with: edge)
                if case .app(let t) = last {
                    XCTAssertEqual(t.bundleID, "B", context)
                    XCTAssertTrue(try XCTUnwrap(t.hitArea).contains(dock.convertPoint(toScreen: edge.locationInWindow)), context)
                } else { XCTFail("No B hover target at shelf edge: " + context) }

                // No animation has elapsed: the extra strip is hover-only, never an action/menu.
                XCTAssertNil(root.icons.menu(for: edge), context)
                XCTAssertEqual(root.icons.menu(for: b)?.items.first?.title, "B", context)
                for main in [cells.centers[2], cells.centers[3]] {
                    root.icons.mouseMoved(with: a)
                    let blank = try event(main, depth: center)
                    root.icons.mouseMoved(with: blank)
                    if case .away = last {} else { XCTFail("Blank shelf selected a tile: " + context) }
                    XCTAssertNil(root.icons.menu(for: blank), context)
                }
                root.icons.mouseMoved(with: b)
                let outside = try event(cells.centers[1], depth: m.shelfThickness + m.overhang + 4)
                root.icons.mouseMoved(with: outside)
                if case .away = last {} else { XCTFail("Leaving the shelf must allow travel to the panel: " + context) }
                root.icons.resetHover()
            }
        }
    }
}
