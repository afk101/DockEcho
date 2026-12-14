import AppKit
import XCTest
@testable import DockEcho

@MainActor
final class HoverNameTests: XCTestCase {
    private let suite = UUID().uuidString
    private lazy var defaults = UserDefaults(suiteName: suite)!

    override func tearDown() {
        MainActor.assumeIsolated { defaults.removePersistentDomain(forName: suite) }
    }

    func testSearchSeparatesNamesFromMagnificationAndPreviewDelays() {
        for query in ["悬停名称", "停留后", "图标 名称提示"] {
            let result = SettingsSearchIndex.results(for: query).first
            XCTAssertEqual(result?.title, "悬停名称", query)
            XCTAssertEqual(result?.path, "显示器与外观 › 所有副本的外观")
            XCTAssertNil(result?.parent)
        }
    }

    func testLocalOnlyDefaultPresetsAndReset() throws {
        XCTAssertEqual(HoverNameMode.load(defaults: defaults), .original)
        for bad in ["future", 1, ["off"]] as [Any] {
            defaults.set(bad, forKey: HoverNameMode.key)
            XCTAssertEqual(HoverNameMode.load(defaults: defaults), .original)
        }
        let display = DisplayChoice(id: UUID().uuidString, name: "Studio", frame: .zero)
        let page = DisplaySettingsModel(defaults: defaults, displays: [display])
        XCTAssertEqual(defaults.array(forKey: HoverNameMode.key) as? [String], ["off"])
        let v1 = PortableSetting.snapshot(defaults)
        page.hoverName = .delayed
        XCTAssertFalse(page.usesDefaultAppearance)
        XCTAssertEqual(PortableSetting.snapshot(defaults), v1)
        XCTAssertEqual(DisplaySettingsModel(defaults: defaults, displays: []).hoverName, .delayed)
        for preset in [ShelfPreset.mist, .original] {
            page.presetChoice.wrappedValue = preset
            page.applyPreset(preset, for: page.shelfEditID, online: [display])
            XCTAssertEqual(HoverNameMode.load(defaults: defaults), .delayed)
        }
        page.editsDisplayShelf = true
        page.customShelf.wrappedValue = true
        page.editShelf.appearance.theme.wrappedValue = .dark
        let profile = page.profile
        page.hoverName = .off
        XCTAssertEqual(HoverNameMode.load(defaults: defaults), .off)
        XCTAssertEqual(PortableSetting.snapshot(defaults), v1)
        page.resetAppearance()
        XCTAssertTrue(page.usesDefaultAppearance)
        XCTAssertNil(defaults.object(forKey: HoverNameMode.key))
        XCTAssertEqual(DisplayPreferences.load(for: display.id, defaults: defaults), profile)
    }

    func testOnlyAVisibleNeighborSkipsDwellAndSupersededCallbacksStayCancelled() {
        let dwell = HoverNameDwell()
        var deliveries = [Int]()
        func point(_ index: Int, visible: Bool = false) {
            dwell.move(to: index, mode: .delayed, visible: visible) { deliveries.append(index) }
        }
        point(0)
        point(1)
        dwell.cancel()
        let start = ProcessInfo.processInfo.systemUptime
        point(0)
        point(0)
        XCTAssertNil(dwell.ready)
        let timeout = Date().addingTimeInterval(2)
        while deliveries.isEmpty && Date() < timeout { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertEqual(deliveries, [0])
        XCTAssertGreaterThanOrEqual(ProcessInfo.processInfo.systemUptime - start, 0.25)
        XCTAssertEqual(dwell.ready, 0)
        point(1, visible: true)
        XCTAssertEqual(dwell.ready, 1)
        point(2) // 上一格被实际预览遮挡，不算已经显示。
        XCTAssertNil(dwell.ready)
        dwell.cancel()
        point(1)
        dwell.move(to: nil, mode: .delayed, visible: false) { XCTFail() }
        RunLoop.main.run(until: Date().addingTimeInterval(HoverNameMode.delay + 0.05))
        XCTAssertEqual(deliveries, [0])
        XCTAssertNil(dwell.ready)
    }

    func testDefaultShortNameKeepsItsSizeAndGapUntilTheAvailableScreenRunsOut() {
        let icon = NSRect(x: 90, y: 80, width: 48, height: 48)
        let size = NSSize(width: 46, height: 24)
        let area = NSRect(x: 0, y: 0, width: 240, height: 170)
        XCTAssertEqual(DockOrientation.bottom.hoverNameFrame(for: icon, size: size, in: area),
                       NSRect(x: 91, y: 136, width: 46, height: 24))
        XCTAssertEqual(DockOrientation.left.hoverNameFrame(for: icon, size: size, in: area),
                       NSRect(x: 148, y: 92, width: 46, height: 24))
        XCTAssertEqual(DockOrientation.right.hoverNameFrame(for: icon, size: size, in: area),
                       NSRect(x: 34, y: 92, width: 46, height: 24))
        XCTAssertNil(DockOrientation.bottom.hoverNameFrame(for: icon, size: size, in: area.insetBy(dx: 0, dy: 12)))
    }

    func testMiddleTruncationUsesBothAxesAndNeverPushesNameAcrossIcon() throws {
        let area = NSRect(x: 24, y: 31, width: 200, height: 112)
        let long = NSSize(width: 730, height: 24)
        for edge in [DockOrientation.bottom, .left, .right] {
            for start in [CGFloat(0), edge.length(of: area) - 16] {
                let icon = edge.strip(in: area, start: start, length: 16, distance: 4, thickness: 16)
                let frame = try XCTUnwrap(edge.hoverNameFrame(for: icon, size: long, in: area))
                XCTAssertTrue(area.contains(frame))
                XCTAssertFalse(frame.intersects(icon))
                XCTAssertLessThan(frame.width, long.width)
                XCTAssertEqual(frame.height, long.height)
                XCTAssertNil(edge.hoverNameFrame(for: icon, size: long, in: icon))
            }
        }
    }

    func testDelayedCopySignalsPreviewFirstAndOffKeepsTheSameHitAndLayers() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.screens.first)
        HoverNameMode.delayed.save(defaults: defaults)
        let window = DockWindow(defaults: defaults)
        defer { window.resetHover(); window.close() }
        let root = try XCTUnwrap(window.contentView as? DockRootView)
        let icons = root.icons
        let items = ["访达", String(repeating: "影集", count: 50)].enumerated().map {
            DockItem(id: "sample\($0.offset)", url: DockPreviewSample.front.url, name: $0.element, isRunning: true, kind: .app)
        }
        var events = [String]()
        window.onHover = { if case .app(let target) = $0 { events.append(target.bundleID) } }
        window.update(items: items, settings: DockSettings(orientation: .right), on: screen,
                      style: DockStyle(reduceMotion: true))
        let layers = try XCTUnwrap(icons.layer?.sublayers)
        let tiles = layers.filter { $0.contents != nil }
        let tip = try XCTUnwrap(layers.first { $0.sublayers?.first is CATextLayer })
        let text = try XCTUnwrap(tip.sublayers?.first as? CATextLayer)
        func point(_ slot: Int) throws {
            let p = icons.convert(tiles[slot].position, to: nil)
            XCTAssertTrue(icons.wantsMouse(atWindowPoint: p))
            icons.mouseMoved(with: try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: p, modifierFlags: [],
                timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)))
        }
        try point(0)
        XCTAssertEqual(events, ["sample0"])
        XCTAssertEqual(tip.opacity, 0)
        RunLoop.main.run(until: Date().addingTimeInterval(HoverNameMode.delay + 0.08))
        XCTAssertEqual(tip.opacity, 1)
        XCTAssertEqual(text.string as? String, "访达")
        try point(1)
        XCTAssertEqual(text.string as? String, items[1].name)
        XCTAssertEqual(text.truncationMode, .middle)
        XCTAssertTrue(icons.bounds.contains(tip.frame))
        HoverNameMode.off.save(defaults: defaults)
        XCTAssertEqual(tip.opacity, 0)
        try point(0)
        XCTAssertEqual(events, ["sample0", "sample1", "sample0"])
        XCTAssertEqual(tip.opacity, 0)
        XCTAssertEqual(icons.layer?.sublayers, layers)
        HoverNameMode.delayed.save(defaults: defaults)
        try point(0)
        window.screenWillChange()
        RunLoop.main.run(until: Date().addingTimeInterval(HoverNameMode.delay + 0.08))
        XCTAssertEqual(tip.opacity, 0)
    }
}
