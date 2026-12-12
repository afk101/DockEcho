import AppKit
import XCTest
@testable import DockEcho

extension MouseFixture {
    func makeView() -> IconsView {
        _ = NSApplication.shared
        let view = IconsView(frame: NSRect(x: 0, y: 0, width: 180, height: 90))
        view.mouseShortcuts.defaults = defaults
        view.mouseShortcuts.actions = actions
        view.configure(items: [item], settings: DockSettings())
        return view
    }

    func left(_ view: IconsView, _ flags: NSEvent.ModifierFlags = [], count: Int = 1) throws {
        view.mouseDown(with: try event(.leftMouseDown, flags, count))
        view.mouseUp(with: try event(.leftMouseUp, flags, count))
    }

    func event(_ type: NSEvent.EventType, _ flags: NSEvent.ModifierFlags, _ count: Int) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with: type, location: NSPoint(x: 90, y: 35),
            modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
            eventNumber: 0, clickCount: count, pressure: 1))
    }

    func middle(_ view: IconsView) throws {
        // NSEvent.mouseEvent(.otherMouseDown) produces button 0, not the wheel button.
        func center(_ type: CGEventType) throws -> NSEvent {
            let mouse = try XCTUnwrap(CGEvent(mouseEventSource: nil, mouseType: type,
                                               mouseCursorPosition: quartzPoint(), mouseButton: .center))
            let event = try XCTUnwrap(NSEvent(cgEvent: mouse))
            XCTAssertEqual(event.buttonNumber, 2)
            return event
        }
        view.otherMouseDown(with: try center(.otherMouseDown))
        view.otherMouseUp(with: try center(.otherMouseUp))
    }

    private func quartzPoint() throws -> CGPoint {
        // A detached view consumes Cocoa screen coordinates; CG starts at the top left.
        CGPoint(x: 90, y: try XCTUnwrap(NSScreen.screens.first).frame.height - 35)
    }

    func wheel(_ view: IconsView, _ delta: Int32) throws {
        let wheel = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1,
                                          wheel1: delta, wheel2: 0, wheel3: 0))
        wheel.location = try quartzPoint()
        let event = try XCTUnwrap(NSEvent(cgEvent: wheel))
        XCTAssertEqual(event.locationInWindow, NSPoint(x: 90, y: 35))
        view.scrollWheel(with: event)
    }
}

final class MouseGestureTests: XCTestCase {
    @MainActor func testDefaultLeftClickIsSynchronousAndOtherGesturesAreOptIn() throws {
        let f = try MouseFixture()
        defer { f.close() }
        let view = f.makeView()
        let old = MouseFixture.Request.activate(f.item.url, onCopy: false)
        try f.left(view)
        XCTAssertEqual(f.requests, [old])
        try f.left(view, [.option, .command], count: 2)
        try f.middle(view)
        try f.wheel(view, 1)
        XCTAssertEqual(f.requests, [old, old])
        XCTAssertEqual(f.frontReads, 0)
        XCTAssertEqual(f.windowReads, 0)
    }

    @MainActor func testOnlyOrdinaryClickPassesTheCopyDisplayToActivation() throws {
        let f = try MouseFixture()
        defer { f.close() }
        let view = f.makeView()
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let frame = NSRect(origin: NSPoint(x: screen.frame.midX, y: screen.frame.midY), size: view.frame.size)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.contentView = view
        XCTAssertEqual(panel.screen, screen)
        try f.left(view)
        XCTAssertEqual(f.requests, [.activate(f.item.url, onCopy: true)])
        f.bind(.optionClick, to: .originalScreen)
        f.ids = []
        try f.left(view, [.option])
        XCTAssertEqual(f.requests.last, .activate(f.item.url, onCopy: false))
        f.ids = [1]
        f.bind(.doubleClick, to: .maximize)
        try f.left(view)
        try f.left(view, count: 2)
        XCTAssertEqual(f.requests.last, .window(1, .maximize))
        XCTAssertEqual(f.requests.count, 3)
        XCTAssertFalse(panel.isVisible)
    }

    @MainActor func testCommandWinsThenOptionThenActiveClickAndMiddleIsIndependent() throws {
        let f = try MouseFixture()
        defer { f.close() }
        let view = f.makeView()
        f.bind(.commandClick, to: .reveal)
        f.bind(.optionClick, to: .originalScreen)
        f.bind(.doubleClick, to: .maximize)
        f.bind(.activeClick, to: .toggleMinimize)
        f.bind(.middleClick, to: .newWindow)
        try f.left(view, [.command, .option])
        try f.left(view, [.option])
        try f.middle(view)
        XCTAssertEqual(f.requests, [.reveal(f.item.url), .window(1, .focus), .newWindow(f.item.url)])
        f.bind(.commandClick, to: .off)
        try f.left(view, [.command, .option])
        XCTAssertEqual(f.requests.last, .window(1, .focus))
        f.bind(.doubleClick, to: .off)
        try f.left(view)
        f.active = false
        try f.left(view)
        XCTAssertEqual(f.requests.suffix(2), [.window(1, .minimize), .window(1, .focus)])
        XCTAssertEqual(f.requests.count, 6)
    }

    @MainActor func testSecondDownCancelsSingleEvenWhenHeldThroughTheDeadline() throws {
        let f = try MouseFixture()
        defer { f.close() }
        let view = f.makeView()
        f.bind(.doubleClick, to: .maximize)
        try f.left(view)
        XCTAssertTrue(f.requests.isEmpty)
        view.mouseDown(with: try f.event(.leftMouseDown, [], 2))
        RunLoop.main.run(until: Date().addingTimeInterval(NSEvent.doubleClickInterval + 0.08))
        XCTAssertTrue(f.requests.isEmpty)
        view.mouseUp(with: try f.event(.leftMouseUp, [], 2))
        XCTAssertEqual(f.requests, [.window(1, .maximize)])
        XCTAssertEqual(f.windowReads, 1)
    }

    @MainActor func testOnlyCurrentSingleSurvivesAndTurningDoubleOffRemovesDelay() throws {
        let f = try MouseFixture()
        defer { f.close() }
        let view = f.makeView()
        f.bind(.doubleClick, to: .maximize)
        f.bind(.click, to: .reveal)
        try f.left(view)
        view.configure(items: [f.item], settings: DockSettings())
        try f.left(view)
        let secondCopy = f.makeView()
        try f.left(secondCopy)
        XCTAssertTrue(f.requests.isEmpty)
        RunLoop.main.run(until: Date().addingTimeInterval(NSEvent.doubleClickInterval + 0.08))
        XCTAssertEqual(f.requests, [.reveal(f.item.url)])
        f.bind(.doubleClick, to: .off)
        f.bind(.click, to: .activate)
        try f.left(view)
        XCTAssertEqual(f.requests.last, .activate(f.item.url, onCopy: false))
    }

    @MainActor func testDelayedActionRechecksSettingsAndFrontApp() throws {
        let f = try MouseFixture()
        defer { f.close() }
        let view = f.makeView()
        f.bind(.activeClick, to: .toggleMinimize)
        f.bind(.doubleClick, to: .maximize)
        try f.left(view)
        f.active = false
        RunLoop.main.run(until: Date().addingTimeInterval(NSEvent.doubleClickInterval + 0.08))
        XCTAssertTrue(f.requests.isEmpty)
        try f.left(view)
        f.bind(.click, to: .off)
        RunLoop.main.run(until: Date().addingTimeInterval(NSEvent.doubleClickInterval + 0.08))
        XCTAssertTrue(f.requests.isEmpty)
    }

    @MainActor func testFolderClickStillOpensImmediatelyWithoutUsingAppPreferences() throws {
        let f = try MouseFixture()
        defer { f.close() }
        let view = f.makeView()
        let url = f.item.url.appendingPathComponent("Contents")
        let folder = DockItem(id: url.path, url: url, name: "目录", isRunning: false, kind: .folder)
        view.configure(items: [folder], settings: DockSettings())
        f.bind(.click, to: .off)
        f.bind(.doubleClick, to: .maximize)
        f.bind(.optionClick, to: .reveal)
        try f.left(view, [.option])
        XCTAssertEqual(f.requests, [.activate(url, onCopy: false)])
        XCTAssertEqual(f.windowReads, 0)
    }

    @MainActor func testPhysicalNotchesCycleInBothDirectionsAndCanBeDisabledSeparately() throws {
        let f = try MouseFixture()
        defer { f.close() }
        let view = f.makeView()
        f.bind(.scrollDown, to: .nextWindow)
        f.bind(.scrollUp, to: .previousWindow)
        for delta: Int32 in [-1, -1, -1, 1, 1] { try f.wheel(view, delta) }
        XCTAssertEqual(f.requests, [2, 3, 1, 3, 2].map { .window($0, .focus) })
        f.bind(.scrollDown, to: .off)
        try f.wheel(view, -1)
        XCTAssertEqual(f.requests.count, 5)
    }

    func testContinuousSwipeMomentumAndUnphasedPrecisionBursts() {
        var filter = MouseScrollFilter()
        func scroll(_ phase: NSEvent.Phase, _ time: TimeInterval, momentum: NSEvent.Phase = [],
                    x: CGFloat = 0, y: CGFloat = 2) -> MouseGesture? {
            filter.gesture(x: x, y: y, phase: phase, momentum: momentum, precise: true, timestamp: time)
        }
        XCTAssertNil(scroll(.began, 0, x: 4))
        XCTAssertEqual(scroll(.changed, 0.01), .scrollUp)
        XCTAssertNil(scroll(.changed, 0.04))
        XCTAssertNil(scroll(.ended, 0.05))
        XCTAssertNil(scroll([], 0.06, momentum: .began))
        XCTAssertNil(scroll([], 0.45, momentum: .changed))
        XCTAssertEqual(scroll(.began, 0.6, y: -2), .scrollDown)
        XCTAssertNil(scroll(.cancelled, 0.62))
        XCTAssertEqual(scroll([], 1), .scrollUp)
        XCTAssertNil(scroll([], 1.02))
        XCTAssertNil(scroll([], 1.12))
        XCTAssertEqual(scroll([], 1.5), .scrollUp)
    }
}
