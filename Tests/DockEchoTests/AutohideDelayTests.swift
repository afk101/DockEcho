import AppKit
import XCTest
@testable import DockEcho

@MainActor
final class AutohideDelayTests: XCTestCase {
    private let suite = UUID().uuidString
    private lazy var defaults = UserDefaults(suiteName: suite)!
    private let frame = NSRect(x: -1200, y: -300, width: 1000, height: 800)
    private let reduced = DockStyle(reduceMotion: true)

    override func tearDown() {
        MainActor.assumeIsolated { defaults.removePersistentDomain(forName: suite) }
    }

    private func read(_ record: [String: Any]) throws -> DisplayPreferences {
        let key = DisplayPreferenceConstants.keyPrefix + "A"
        let bytes = try PropertyListSerialization.data(fromPropertyList: record, format: .binary, options: 0)
        defaults.set(bytes, forKey: key)
        let result = DisplayPreferences.load(for: "A", defaults: defaults)
        XCTAssertEqual(defaults.data(forKey: key), bytes)
        return result
    }

    private func tick(_ copy: DockWindow, _ point: NSPoint, _ time: Double, shown: Bool, line: UInt = #line) {
        copy.autohideTick(mouse: point, now: Date(timeIntervalSinceReferenceDate: time))
        copy.pointerTick(mouse: point)
        XCTAssertEqual(copy.alphaValue, shown ? 1 : 0, "t=\(time)", line: line)
    }

    func testEachInvalidOrMissingDelayFallsBackWithoutRewritingOtherChoicesOrV1() throws {
        let archive = PortableSetting.snapshot(defaults)
        XCTAssertEqual(try read(["autohide": true]), DisplayPreferences(autohide: true))
        let a = try read(["revealDelay": 1, "retractDelay": "ms800", "orientation": "left"])
        XCTAssertEqual(a, DisplayPreferences(orientation: .left, retractDelay: .ms800))
        let b = try read(["revealDelay": "immediate", "retractDelay": "forever", "tileSize": 48])
        XCTAssertEqual(b, DisplayPreferences(revealDelay: .immediate, tileSize: 48))
        a.save(for: "A", defaults: defaults)
        b.save(for: "B", defaults: defaults)
        XCTAssertEqual(DisplayPreferences.load(for: "A", defaults: defaults), a)
        DisplayPreferences().save(for: "A", defaults: defaults)
        XCTAssertNil(defaults.object(forKey: DisplayPreferenceConstants.keyPrefix + "A"))
        XCTAssertEqual(DisplayPreferences.load(for: "A", defaults: defaults), DisplayPreferences())
        XCTAssertEqual(DisplayPreferences.load(for: "B", defaults: defaults), b)
        XCTAssertEqual(PortableSetting.snapshot(defaults), archive)
    }

    func testSeamPreferencesFallBackIndependentlyAndStayLocalToOneDisplay() throws {
        let archive = PortableSetting.snapshot(defaults)
        let legacy = try read(["revealDelay": "immediate", "orientation": "right"])
        XCTAssertTrue(legacy.protectSeams)
        XCTAssertEqual(legacy.seamDwell, .ms150)
        XCTAssertEqual(legacy.applying(to: DockSettings()).revealDelay, .immediate)
        let invalidFlag = try read(["protectSeams": "no", "seamDwell": "ms300", "retractDelay": "ms800"])
        XCTAssertEqual(invalidFlag, DisplayPreferences(seamDwell: .ms300, retractDelay: .ms800))
        let invalidMinimum = try read(["protectSeams": false, "seamDwell": "ms999", "revealDelay": "ms300"])
        XCTAssertEqual(invalidMinimum, DisplayPreferences(revealDelay: .ms300, protectSeams: false))
        XCTAssertNil(invalidMinimum.applying(to: DockSettings()).seamDwell)
        let off = DisplayPreferences(protectSeams: false, seamDwell: .ms100)
        off.save(for: "A", defaults: defaults)
        invalidFlag.save(for: "B", defaults: defaults)
        let reopened = try XCTUnwrap(UserDefaults(suiteName: suite))
        XCTAssertEqual(DisplayPreferences.load(for: "A", defaults: reopened), off)
        DisplayPreferences().save(for: "A", defaults: reopened)
        XCTAssertNil(defaults.object(forKey: DisplayPreferenceConstants.keyPrefix + "A"))
        XCTAssertEqual(DisplayPreferences.load(for: "B", defaults: reopened), invalidFlag)
        XCTAssertEqual(PortableSetting.snapshot(reopened), archive)
    }

    func testBothSidesOfEachThresholdOnBottomAndSideCopies() throws {
        _ = NSApplication.shared
        let screen = SampleScreen(0xBA29, frame)
        let away = NSPoint(x: frame.midX, y: frame.midY)
        for edge in [DockOrientation.bottom, .right] {
            let hot = edge == .bottom ? NSPoint(x: frame.midX, y: frame.minY + 1)
                : NSPoint(x: frame.maxX - 1, y: frame.midY)
            for (enter, reveal, leave, retract) in [("system", 0.47, "ms150", 0.15),
                                                    ("immediate", 0.0, "ms400", 0.4),
                                                    ("ms300", 0.3, "ms800", 0.8)] {
                let profile = try read(["revealDelay": enter, "retractDelay": leave, "autohide": true,
                                        "edgeDistance": edge == .bottom ? 0 : 16])
                let system = DockSettings(orientation: edge, autohideDelay: 0.47)
                let window = DockWindow(defaults: defaults)
                window.revealScreens = { [screen] }
                defer { window.close() }
                window.update(items: DockPreviewSample.items, settings: profile.applying(to: system),
                              on: screen, style: reduced)
                XCTAssertNil(window.reservation)
                tick(window, hot, 0, shown: reveal == 0)
                if reveal > 0 { tick(window, hot, reveal - 0.001, shown: false) }
                tick(window, hot, reveal + 0.001, shown: true)
                tick(window, away, 1, shown: true)
                tick(window, away, 1 + retract - 0.001, shown: true)
                tick(window, away, 1 + retract + 0.001, shown: false)
            }
        }
    }

    func testOnlyUninterruptedTimeCountsAndRelayoutInvalidatesTheOldWait() {
        _ = NSApplication.shared
        let screen = SampleScreen(0xBA29, frame)
        let away = NSPoint(x: frame.midX, y: frame.midY)
        let hot = NSPoint(x: frame.midX, y: frame.minY + 1)
        let copy = DockWindow(defaults: defaults)
        copy.revealScreens = { [screen] }
        defer { copy.close() }
        var settings = DockSettings(autohide: true, revealDelay: .ms300, retractDelay: .ms800)
        func update() { copy.update(items: DockPreviewSample.items, settings: settings, on: screen, style: reduced) }
        update()
        for n in 0..<5 {
            let start = Double(n) * 0.35
            tick(copy, hot, start, shown: false)
            tick(copy, hot, start + 0.299, shown: false)
            tick(copy, away, start + 0.31, shown: false)
        }
        tick(copy, hot, 2, shown: false)
        settings.revealDelay = .system
        update()
        tick(copy, hot, 2.6, shown: false)
        settings.edgeDistance = 16
        update()
        tick(copy, hot, 3.2, shown: false)
        copy.screenWillChange()
        tick(copy, hot, 4, shown: false)
        copy.orderOut(nil)
        tick(copy, hot, 5, shown: false)
        update() // 同一快照不应令等待一直重新开始。
        tick(copy, hot, 5.501, shown: true)
        tick(copy, away, 6, shown: true)
        tick(copy, hot, 6.79, shown: true)
        tick(copy, away, 6.81, shown: true)
        settings.retractDelay = .ms400
        update()
        tick(copy, away, 7.3, shown: true)
        copy.holdsPreview = { true }
        tick(copy, away, 8, shown: true)
        copy.holdsPreview = nil
        tick(copy, away, 9, shown: true)
        tick(copy, away, 9.399, shown: true)
        tick(copy, away, 9.401, shown: false)
    }

    func testAlwaysVisibleNativeAndOverlapIgnoreTheTwoOverrides() throws {
        _ = NSApplication.shared
        let screen = SampleScreen(0xBA29, frame)
        let away = NSPoint(x: frame.midX, y: frame.midY)
        let hot = NSPoint(x: frame.midX, y: frame.minY + 1)
        let copy = DockWindow(defaults: defaults)
        copy.revealScreens = { XCTFail("同屏覆盖和重叠隐藏不应查询接缝"); return [] }
        defer { copy.close() }
        var settings = DockSettings(autohideDelay: 0.47, revealDelay: .immediate, retractDelay: .ms800)
        copy.update(items: DockPreviewSample.items, settings: settings, on: screen, style: reduced)
        tick(copy, away, 0, shown: true)
        tick(copy, away, 1, shown: true)
        settings.autohide = true
        copy.update(items: DockPreviewSample.items, settings: settings, on: screen, centerTiles: true, style: reduced)
        tick(copy, hot, 2, shown: false)
        tick(copy, hot, 2.469, shown: false)
        tick(copy, hot, 2.471, shown: true)
        tick(copy, away, 3, shown: true)
        tick(copy, away, 3.151, shown: false)
        settings.revealDelay = .ms300
        copy.update(items: DockPreviewSample.items, settings: settings, on: screen, style: reduced, hideOnOverlap: true)
        let shelf = try XCTUnwrap(copy.overlapShelf)
        for t in [4.0, 4.3] {
            let now = Date(timeIntervalSinceReferenceDate: t)
            copy.receiveOverlap(true, for: shelf, started: now, now: now)
        }
        tick(copy, away, 4.3, shown: true)
        tick(copy, away, 4.451, shown: false)
        tick(copy, hot, 4.46, shown: true)
    }
}
