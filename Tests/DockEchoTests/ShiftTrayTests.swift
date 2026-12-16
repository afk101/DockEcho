import AppKit
import Carbon.HIToolbox
import Combine
import XCTest
@testable import DockEcho

/// 和真实面板走同一条 AppKit 拖放路径。只替换全局输入、上屏操作与两块屏的几何。
private final class HiddenDropPanel: DockPopoverPanel {
    var shown = false
    override var isVisible: Bool { shown }
    override func orderFrontRegardless() { shown = true }
    override func orderOut(_ sender: Any?) { shown = false }
}

@MainActor private final class ShiftFixture {
    let files: TrayCopyFixture
    let panels: DockPanels
    let privacy: PreviewPrivacy
    let drag = FileDrag()
    let controller: ShiftTrayController
    var defaults: UserDefaults { files.defaults }
    var board: NSPasteboard { drag.draggingPasteboard }
    var store: FileTrayStore { panels.fileTray.tray.store }
    var screens = [
        PreviewPrivacyDisplay(id: "左", name: "同名", frame: NSRect(x: -800, y: 100, width: 800, height: 600)),
        PreviewPrivacyDisplay(id: "右", name: "同名", frame: NSRect(x: 0, y: 0, width: 1200, height: 800))
    ]
    var point = NSPoint(x: -120, y: 500)
    var held = true
    var shift = true
    var trusted = true
    var installations = 0
    var reads = 0
    var shown = 0
    var rejectMonitor = false
    var clock: TimeInterval = 2
    var monitors: [NSEvent.EventTypeMask.RawValue: (NSEvent) -> Void] = [:]

    init() throws {
        _ = NSApplication.shared
        files = try TrayCopyFixture()
        let defaults = files.defaults
        panels = DockPanels(defaults: defaults)
        var displays: (() -> [PreviewPrivacyDisplay])?
        privacy = PreviewPrivacy(defaults: defaults, screens: { _ in displays?() ?? [] })
        controller = ShiftTrayController(defaults: defaults, privacy: privacy, store: panels.trayStore)
        displays = { [weak self] in self?.screens ?? [] }
        controller.observe = { [unowned self] mask, handler in
            installations += 1
            guard !rejectMonitor else { return nil }
            XCTAssertNil(monitors[mask.rawValue])
            monitors[mask.rawValue] = handler
            return AnyCancellable { [weak self] in self?.monitors[mask.rawValue] = nil }
        }
        controller.authorized = { [unowned self] in trusted }
        controller.dragBoard = { [unowned self] in reads += 1; return board }
        controller.held = { [unowned self] in held }
        controller.shift = { [unowned self] in shift }
        controller.pointer = { [unowned self] in point }
        controller.now = { [unowned self] in clock }
        controller.visibleFrame = { [unowned self] key in visible(key) }
        controller.makePanel = { [unowned self] view in shown += 1; return HiddenDropPanel(content: view) }
        controller.refresh()
    }

    func visible(_ key: String) -> NSRect? {
        screens.first { $0.id == key }?.frame.insetBy(dx: 30, dy: 34)
    }

    func enable() {
        defaults.set(true, forKey: FileTrayConstants.enabledKey)
        defaults.set(true, forKey: FileTrayConstants.shiftKey)
    }

    func stop() {
        defaults.set(false, forKey: FileTrayConstants.enabledKey)
        XCTAssertTrue(monitors.isEmpty)
        board.releaseGlobally()
    }

    func send(_ kind: NSEvent.EventType) throws {
        clock += 0.01
        let flags: NSEvent.ModifierFlags = shift ? .shift : []
        let event: NSEvent?
        switch kind {
        case .flagsChanged, .keyDown:
            event = NSEvent.keyEvent(with: kind, location: point, modifierFlags: flags, timestamp: clock,
                windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
                isARepeat: false, keyCode: UInt16(kind == .flagsChanged ? kVK_Shift : kVK_Escape))
        default:
            event = NSEvent.mouseEvent(with: kind, location: point, modifierFlags: flags, timestamp: clock,
                windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
        }
        let input = try XCTUnwrap(event)
        for (mask, receive) in monitors where NSEvent.EventTypeMask(rawValue: mask).contains(.init(type: kind)) { receive(input) }
    }

    func begin(_ file: URL) throws {
        held = true
        shift = true
        try send(.leftMouseDown)
        board.clearContents()
        XCTAssertTrue(board.writeObjects([file as NSURL]))
        try send(.leftMouseDragged)
    }

    func enter() throws -> ShiftTrayTarget {
        let panel = try XCTUnwrap(controller.panel)
        let view = try XCTUnwrap(panel.contentView as? ShiftTrayTarget)
        drag.draggingDestinationWindow = panel
        drag.draggingLocation = NSPoint(x: panel.frame.width / 2, y: panel.frame.height / 2)
        point = panel.convertPoint(toScreen: drag.draggingLocation)
        XCTAssertEqual(view.draggingEntered(drag), .copy)
        return view
    }
}

@MainActor final class ShiftTrayTests: XCTestCase {
    func testNoObservationWithoutBothSwitchesPermissionAndMonitor() throws {
        let f = try ShiftFixture()
        defer { f.stop() }
        XCTAssertEqual(f.installations, 0)
        f.defaults.set(true, forKey: FileTrayConstants.shiftKey)
        XCTAssertEqual(f.installations, 0)
        f.trusted = false
        f.enable()
        XCTAssertEqual(f.installations, 0)
        f.trusted = true
        f.rejectMonitor = true
        f.controller.refresh()
        XCTAssertTrue(f.monitors.isEmpty)
        try f.begin(f.files.file())
        XCTAssertEqual(f.reads, 0)
        f.rejectMonitor = false
        f.controller.refresh()
        XCTAssertEqual(f.monitors.count, 1)
        f.privacy.presentationProtected = true
        XCTAssertTrue(f.monitors.isEmpty)
        try f.send(.leftMouseDown)
        XCTAssertEqual(f.reads, 0)
        XCTAssertNil(f.controller.panel)
    }

    func testRequiresFreshFileDragAndShiftNotClickTextOrOldBoard() throws {
        let f = try ShiftFixture()
        defer { f.stop() }
        f.enable()
        let file = try f.files.file()
        XCTAssertTrue(f.board.writeObjects([file as NSURL]))
        try f.send(.leftMouseDragged)
        try f.send(.leftMouseDown)
        try f.send(.flagsChanged)
        try f.send(.leftMouseDragged)
        for values: [NSPasteboardWriting] in [[], ["纯文本" as NSString], [file as NSURL, "混合" as NSString]] {
            try f.send(.leftMouseDown)
            f.board.clearContents()
            if !values.isEmpty { XCTAssertTrue(f.board.writeObjects(values)) }
            try f.send(.leftMouseDragged)
            try f.send(.leftMouseUp)
        }
        try f.send(.leftMouseDown)
        f.board.clearContents()
        XCTAssertTrue(f.board.writeObjects([file as NSURL]))
        f.shift = false
        try f.send(.leftMouseDragged)
        XCTAssertEqual(f.shown, 0)
        f.point = NSPoint(x: -330, y: 300)
        try f.send(.leftMouseDragged)
        f.point = NSPoint(x: -300, y: 325)
        try f.send(.leftMouseDragged)
        f.shift = true
        try f.send(.flagsChanged)
        let frame = try XCTUnwrap(f.controller.panel?.frame)
        XCTAssertLessThan(frame.maxX, f.point.x)
        XCTAssertLessThan(frame.maxY, f.point.y)
        XCTAssertEqual(f.shown, 1)
        f.shift = false
        try f.send(.flagsChanged)
        f.shift = true
        try f.send(.leftMouseDragged)
        XCTAssertNil(f.controller.panel)
        XCTAssertEqual(f.shown, 1)
        XCTAssertTrue(f.store.items.isEmpty)
    }

    func testCrossingAtTopMovesOneNonKeyPanelAndOutsideReleaseAddsNothing() throws {
        let f = try ShiftFixture()
        defer { f.stop() }
        f.enable()
        try f.begin(f.files.file())
        let panel = try XCTUnwrap(f.controller.panel)
        XCTAssertFalse(panel.canBecomeKey || panel.canBecomeMain)
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
        XCTAssertTrue(try XCTUnwrap(f.visible("左")).contains(panel.frame))
        XCTAssertFalse(panel.frame.contains(f.point))
        let frame = panel.frame
        f.point.x -= 20
        try f.send(.leftMouseDragged)
        XCTAssertEqual(panel.frame, frame)
        for (point, key) in [(NSPoint(x: 0, y: 800), "右"), (NSPoint(x: -799, y: 700), "左"),
                             (NSPoint(x: 1199, y: 0), "右")] {
            f.point = point
            try f.send(.leftMouseDragged)
            XCTAssertTrue(f.controller.panel === panel)
            XCTAssertTrue(try XCTUnwrap(f.visible(key)).contains(panel.frame))
            XCTAssertFalse(panel.frame.contains(f.point))
        }
        let target = try f.enter()
        XCTAssertTrue(target.targeted)
        target.draggingExited(f.drag)
        XCTAssertFalse(target.targeted)
        f.point.x = panel.frame.maxX + 20
        f.held = false
        try f.send(.leftMouseUp)
        XCTAssertNil(f.controller.panel)
        XCTAssertFalse(panel.isVisible)
        XCTAssertEqual(f.shown, 1)
        XCTAssertTrue(f.store.items.isEmpty)
    }

    func testAllEdgesAndInteriorLeaveThePointerClear() throws {
        let screen = NSRect(x: -800, y: -450, width: 800, height: 450)
        let visible = screen.insetBy(dx: 16, dy: 48)
        for x in stride(from: -800, through: 0, by: 20) {
            for y in stride(from: -450, through: 0, by: 15) {
                let p = NSPoint(x: x, y: y)
                let r = try XCTUnwrap(ShiftTrayTarget.frame(near: p, from: .zero, in: visible))
                XCTAssertTrue(visible.contains(r))
                XCTAssertFalse(r.insetBy(dx: -10, dy: -10).contains(p))
            }
        }
        XCTAssertNil(ShiftTrayTarget.frame(near: .zero, from: .zero, in: .zero))
    }

    func testDeferredURLOnlyReadAtDropReentryAndMouseUpBeforeDeliveryShareOneStore() throws {
        let f = try ShiftFixture()
        defer { f.stop() }
        f.enable()
        let file = try f.files.file()
        let provider = DeferredDragURL(file)
        let item = NSPasteboardItem()
        try f.send(.leftMouseDown)
        f.board.clearContents()
        XCTAssertTrue(item.setDataProvider(provider, forTypes: [.fileURL]))
        XCTAssertTrue(f.board.writeObjects([item]))
        for _ in 0..<5 { try f.send(.leftMouseDragged) }
        let target = try f.enter()
        target.draggingExited(f.drag)
        XCTAssertEqual(target.draggingUpdated(f.drag), [])
        XCTAssertFalse(target.prepareForDragOperation(f.drag))
        XCTAssertTrue(try f.enter() === target)
        XCTAssertEqual(f.shown, 1)
        f.held = false
        try f.send(.leftMouseUp)
        // Finder 可在松手后才交付。以落在目标内时的 Shift 为准，不要求一直按到回调结束。
        f.clock += 0.3
        f.shift = false
        try f.send(.flagsChanged)
        f.controller.check()
        XCTAssertTrue(target.prepareForDragOperation(f.drag))
        XCTAssertEqual(provider.reads, 0)
        XCTAssertTrue(f.store.items.isEmpty)
        XCTAssertTrue(target.performDragOperation(f.drag))
        XCTAssertEqual(provider.reads, 1)
        XCTAssertFalse(target.performDragOperation(f.drag))
        XCTAssertNil(f.controller.panel)
        XCTAssertEqual(f.store.items.map(\.url), [file])
        XCTAssertEqual(f.panels.fileTray.tray.table.numberOfRows, 1)
        f.drag.draggingSequenceNumber += 1
        try f.begin(file)
        let next = try f.enter()
        target.draggingEnded(f.drag)
        XCTAssertFalse(target.performDragOperation(f.drag))
        XCTAssertTrue(next.prepareForDragOperation(f.drag))
        XCTAssertTrue(next.performDragOperation(f.drag))
        XCTAssertEqual(f.store.items.map(\.url), [file])
        XCTAssertEqual(try Data(contentsOf: file), Data([255, 0, 65]))
    }

    func testRejectMoveWrongBoardSequenceWindowLocationAndReplacedBoard() throws {
        let f = try ShiftFixture()
        defer { f.stop() }
        f.enable()
        let file = try f.files.file()
        try f.begin(file)
        let target = try f.enter()
        let other = FileDrag()
        defer { other.draggingPasteboard.releaseGlobally() }
        other.draggingLocation = f.drag.draggingLocation
        other.draggingDestinationWindow = target.window
        XCTAssertTrue(other.draggingPasteboard.writeObjects([file as NSURL]))
        XCTAssertEqual(target.draggingEntered(other), [])
        XCTAssertFalse(target.prepareForDragOperation(other))
        f.drag.draggingSourceOperationMask = .move
        XCTAssertEqual(target.draggingUpdated(f.drag), [])
        XCTAssertFalse(target.prepareForDragOperation(f.drag))
        f.drag.draggingSourceOperationMask = .copy
        XCTAssertEqual(target.draggingUpdated(f.drag), .copy)
        f.drag.draggingSequenceNumber += 1
        XCTAssertFalse(target.prepareForDragOperation(f.drag))
        f.drag.draggingSequenceNumber -= 1
        f.drag.draggingDestinationWindow = f.panels.fileTray
        XCTAssertFalse(target.prepareForDragOperation(f.drag))
        f.drag.draggingDestinationWindow = f.controller.panel
        f.drag.draggingLocation.x = -1
        XCTAssertFalse(target.prepareForDragOperation(f.drag))
        _ = try f.enter()
        XCTAssertTrue(target.prepareForDragOperation(f.drag))
        f.board.clearContents()
        XCTAssertTrue(f.board.writeObjects([file as NSURL]))
        XCTAssertFalse(target.performDragOperation(f.drag))
        f.controller.check()
        XCTAssertNil(f.controller.panel)
        XCTAssertTrue(f.store.items.isEmpty)
    }

    func testStaleCallbackAfterCancellationLossOfAccessOrSettingsChangeCannotWrite() throws {
        let f = try ShiftFixture()
        defer { f.stop() }
        let file = try f.files.file()
        let actions: [() throws -> Void] = [
            { try f.send(.keyDown) },
            { (f.controller.panel?.contentView as? ShiftTrayTarget)?.draggingEnded(f.drag) },
            { f.shift = false; f.controller.check() },
            { f.board.clearContents(); f.controller.check() },
            { f.trusted = false; f.controller.check() },
            { f.defaults.set(false, forKey: FileTrayConstants.shiftKey) },
            { f.defaults.set(false, forKey: FileTrayConstants.enabledKey) },
            { f.privacy.presentationProtected = true },
            { f.privacy.paused = true },
            { f.privacy.excludeDisplay("左", true) },
            { f.screens.removeLast(); f.controller.check() },
            { f.privacy.invalidated.send() },
            { f.held = false; f.controller.check(); f.clock += 1; f.controller.check() }
        ]
        for cancel in actions {
            f.trusted = true
            f.privacy.presentationProtected = false
            f.privacy.paused = false
            f.privacy.excludeDisplay("左", false)
            f.enable()
            f.controller.refresh()
            f.point = NSPoint(x: -150, y: 400)
            try f.begin(file)
            let target = try f.enter()
            XCTAssertTrue(target.prepareForDragOperation(f.drag))
            try cancel()
            XCTAssertNil(f.controller.panel)
            XCTAssertFalse(target.performDragOperation(f.drag))
            try f.send(.leftMouseDragged)
            XCTAssertNil(f.controller.panel)
            XCTAssertTrue(f.store.items.isEmpty)
        }
    }

    func testProtectionDuringProviderCallbackAndMissingFileRejectWholeBatch() throws {
        let f = try ShiftFixture()
        defer { f.stop() }
        f.enable()
        let file = try f.files.file()
        let provider = DeferredDragURL(file)
        let item = NSPasteboardItem()
        try f.send(.leftMouseDown)
        f.board.clearContents()
        XCTAssertTrue(item.setDataProvider(provider, forTypes: [.fileURL]))
        XCTAssertTrue(f.board.writeObjects([item]))
        try f.send(.leftMouseDragged)
        let target = try f.enter()
        XCTAssertTrue(target.prepareForDragOperation(f.drag))
        provider.onRead = { f.privacy.presentationProtected = true }
        XCTAssertFalse(target.performDragOperation(f.drag))
        XCTAssertEqual(provider.reads, 1)
        XCTAssertTrue(f.store.items.isEmpty)
        f.privacy.presentationProtected = false
        try f.send(.leftMouseDown)
        f.board.clearContents()
        XCTAssertTrue(f.board.writeObjects([file, f.files.root.appendingPathComponent("不存在")] as [NSURL]))
        try f.send(.leftMouseDragged)
        let next = try f.enter()
        XCTAssertTrue(next.prepareForDragOperation(f.drag))
        XCTAssertFalse(next.performDragOperation(f.drag))
        XCTAssertTrue(f.store.items.isEmpty)
    }

    func testNoFallbackToAnotherScreenOrMonitorAfterDisabledDrag() throws {
        let f = try ShiftFixture()
        defer { f.stop() }
        f.enable()
        f.privacy.excludeDisplay("右", true)
        let file = try f.files.file()
        try f.begin(file)
        XCTAssertNotNil(f.controller.panel)
        f.point = NSPoint(x: 12, y: 690)
        try f.send(.leftMouseDragged)
        XCTAssertNil(f.controller.panel)
        f.privacy.excludeDisplay("右", false)
        try f.send(.leftMouseDragged)
        XCTAssertNil(f.controller.panel)
        f.point = NSPoint(x: -20, y: 750)
        try f.begin(file)
        XCTAssertNil(f.controller.panel)
        XCTAssertEqual(f.shown, 1)
        XCTAssertTrue(f.store.items.isEmpty)
    }
}
