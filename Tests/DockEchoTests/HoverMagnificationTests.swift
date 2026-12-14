import AppKit
import XCTest
@testable import DockEcho

@MainActor
final class HoverMagnificationTests: XCTestCase {
    private let suite = UUID().uuidString
    private lazy var defaults = UserDefaults(suiteName: suite)!

    override func tearDown() {
        MainActor.assumeIsolated { defaults.removePersistentDomain(forName: suite) }
    }

    private func read(_ values: [String: Any]) throws -> DisplayPreferences {
        let key = DisplayPreferenceConstants.keyPrefix + "A"
        let data = try PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0)
        defaults.set(data, forKey: key)
        let profile = DisplayPreferences.load(for: "A", defaults: defaults)
        XCTAssertEqual(defaults.data(forKey: key), data)
        return profile
    }

    func testCustomPeakUsesFittedSizeInsteadOfRequestedOrSystemSize() throws {
        let profile = try read(["tileSize": 64, "hoverMagnification": "custom", "magnificationPercent": 150])
        let off = try read(["hoverMagnification": "off"])
        for enabled in [false, true] {
            let system = DockSettings(tileSize: 48, magnification: enabled, largeSize: 96)
            XCTAssertEqual(off.applying(to: system).maxScale, 1)
            for (count, base) in [(4, CGFloat(64)), (44, 21)] {
                let items = Array(repeating: DockPreviewSample.front, count: count)
                let fitted = DockMetrics.fitted(profile.applying(to: system), items: items, available: 1080)
                let metrics = DockMetrics(settings: fitted)
                XCTAssertEqual(metrics.base, base)
                XCTAssertEqual(metrics.spacing, base * 0.12)
                XCTAssertEqual(metrics.maxScale, 1.5)
            }
        }
    }

    func testReadKeepsValidFieldsAndFallsBackOnlyForMissingOrInvalidValues() throws {
        let old: [String: Any] = ["orientation": "right", "notificationBadge": "hidden", "iconSpacing": "loose"]
        var expected = DisplayPreferences(orientation: .right, iconSpacing: .loose, notificationBadge: .hidden)
        XCTAssertEqual(try read(old), expected)
        expected.hoverMagnification = .custom
        for invalid: Any in [109, 201, 141, -10, 150.5, "150", false, Double.nan] as [Any] {
            let record = old.merging(["hoverMagnification": "custom", "magnificationPercent": invalid]) { $1 }
            XCTAssertEqual(try read(record), expected)
        }
        expected.hoverMagnification = .system
        expected.magnificationPercent = 165
        for invalid: Any in ["unknown", 1, true, ["off"]] as [Any] {
            let record = old.merging(["hoverMagnification": invalid, "magnificationPercent": 165]) { $1 }
            XCTAssertEqual(try read(record), expected)
        }
    }

    func testOnlyExistingEditedCopyChangesAndOverridesSurviveSystemSnapshots() throws {
        _ = NSApplication.shared
        let main = try XCTUnwrap(NSScreen.screens.first)
        let dock = SampleDock(id: ScreenGeometry.displayID(main))
        let left = SampleScreen(0xBA11, NSRect(x: -1080, y: 0, width: 1080, height: 800))
        let right = SampleScreen(0xBA12, left.frame.offsetBy(dx: 5000, dy: 0))
        let a = DisplayChoice(id: UUID().uuidString, name: "Studio", frame: left.frame)
        let b = DisplayChoice(id: UUID().uuidString, name: "Studio", frame: right.frame)
        let page = DisplaySettingsModel(defaults: defaults, displays: [a, b])
        let edit = page.edit(a)
        var reduced = false
        var windows = [CGDirectDisplayID: DockWindow]()
        var shows = 0
        let host = DockController(realDock: dock, defaults: defaults, cover: dock) {
            windows[$0.displayID] = $0
            shows += 1
        }
        host.connectedScreens = { [main, left, right] }
        host.displayKey = { $0 === left ? a.id : $0 === right ? b.id : "main" }
        host.readReduceMotion = { reduced }
        host.observeDisplayPreferences()
        defer { host.copiesHidden = true }
        let archive = PortableSetting.snapshot(defaults)
        let items = DockPreviewSample.items
        var system = DockSettings(tileSize: 80, largeSize: 96)
        host.applyDockSnapshot(system, items: items)
        let window = try XCTUnwrap(windows[left.number])
        let icons = try XCTUnwrap((window.contentView as? DockRootView)?.icons)
        let other = try XCTUnwrap((windows[right.number]?.contentView as? DockRootView)?.icons)
        let layers = icons.layer?.sublayers, untouched = other.layer?.sublayers
        let layout = host.iconLayout(for: a)
        edit.hoverMagnification.wrappedValue = .custom
        XCTAssertEqual(icons.metrics.maxScale, 1.35)
        for percent in stride(from: 110, through: 200, by: 5) {
            edit.magnificationPercent.wrappedValue = percent
            XCTAssertEqual(icons.metrics.maxScale, min(1.6, CGFloat(percent) / 100))
            XCTAssertEqual(host.iconLayout(for: a), layout)
            XCTAssertEqual(icons.layer?.sublayers, layers)
            XCTAssertEqual(other.layer?.sublayers, untouched)
            XCTAssertEqual(other.metrics.maxScale, 1)
        }
        XCTAssertEqual(shows, 2)
        XCTAssertNil(host.countRefresh)
        XCTAssertEqual(host.settings, system)
        XCTAssertTrue(icons.metrics.settings.launchAnimation)
        system.magnification = true
        host.applyDockSnapshot(system, items: items)
        XCTAssertEqual(icons.metrics.maxScale, 1.6)
        XCTAssertEqual(other.metrics.maxScale, 1.2)
        for mode in [DockMagnification.off, .system, .custom] {
            edit.hoverMagnification.wrappedValue = mode
            XCTAssertEqual(icons.metrics.maxScale, mode == .off ? 1 : mode == .custom ? 1.6 : 1.2)
            XCTAssertEqual(DisplayPreferences.load(for: a.id, defaults: defaults).magnificationPercent, 200)
        }
        let before = defaults.persistentDomain(forName: suite) as NSDictionary?
        for value in [true, false] {
            reduced = value
            NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
                                                        object: nil)
            XCTAssertEqual(host.reduceMotion, value)
            XCTAssertEqual(icons.metrics.maxScale, value ? 1 : 1.6)
            XCTAssertEqual(other.metrics.maxScale, value ? 1 : 1.2)
            XCTAssertEqual(defaults.persistentDomain(forName: suite) as NSDictionary?, before)
        }
        page.refresh([b])
        page.refresh([b, a])
        edit.magnificationPercent.wrappedValue = 110
        XCTAssertEqual(defaults.persistentDomain(forName: suite) as NSDictionary?, before)
        host.copiesHidden = true
        let oldShows = shows
        page.edit(a).wrappedValue = DisplayPreferences()
        XCTAssertEqual(shows, oldShows)
        XCTAssertNil(host.iconLayout(for: a))
        XCTAssertNil(defaults.object(forKey: DisplayPreferenceConstants.keyPrefix + a.id))
        XCTAssertEqual(PortableSetting.snapshot(defaults), archive)
    }

    func testEntryNearPaintedEdgeStaysOnThatIconAndLayoutRefreshRehitsOnlyTheCurrentPoint() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let items = DockPreviewSample.items.filter(\.isRunning)
        for edge in [DockOrientation.bottom, .left, .right] {
            let vertical = edge != .bottom
            var pointer = NSPoint.zero
            let window = DockWindow(defaults: defaults, mouseLocation: { pointer })
            defer { window.close() }
            var events = [String]()
            window.onHover = { hover in
                if case .app(let target) = hover {
                    XCTAssertTrue(target.hitArea?.contains(pointer) == true)
                    events.append(target.bundleID)
                } else { events.append("-") }
            }
            let root = try XCTUnwrap(window.contentView as? DockRootView)
            let icons = root.icons
            func configure(_ mode: DockMagnification) {
                let profile = DisplayPreferences(orientation: edge, hoverMagnification: mode)
                window.update(items: items, settings: profile.applying(to: DockSettings()), on: screen,
                              resizingIcons: true)
                root.layoutSubtreeIfNeeded()
            }
            func event(_ type: NSEvent.EventType) throws -> NSEvent {
                try XCTUnwrap(NSEvent.mouseEvent(with: type, location: window.convertPoint(fromScreen: pointer),
                    modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                    eventNumber: 0, clickCount: 1, pressure: 1))
            }
            configure(.custom)
            let tiles = try XCTUnwrap(icons.layer?.sublayers?.filter { $0.contents != nil })
            let rect = tiles[1].frame
            let point = vertical ? NSPoint(x: rect.midX, y: rect.maxY - 3) : NSPoint(x: rect.minX + 3, y: rect.midY)
            pointer = window.convertPoint(toScreen: icons.convert(point, to: nil))
            XCTAssertEqual(icons.menu(for: try event(.rightMouseDown))?.items.first?.title, items[1].name)
            icons.mouseMoved(with: try event(.mouseMoved))
            XCTAssertEqual(events, [items[1].id])
            XCTAssertEqual(icons.menu(for: try event(.rightMouseDown))?.items.first?.title, items[1].name)
            events.removeAll()
            let frame = tiles[0].frame
            pointer = window.convertPoint(toScreen: NSPoint(x: frame.midX, y: frame.midY))
            configure(.off)
            XCTAssertEqual(events, [items[0].id])
            XCTAssertEqual(icons.menu(for: try event(.rightMouseDown))?.items.first?.title, items[0].name)
            events.removeAll()
            pointer = NSPoint(x: screen.frame.midX, y: screen.frame.midY)
            configure(.custom)
            XCTAssertEqual(events, ["-"])
            XCTAssertFalse(icons.hovering)
        }
    }
}
