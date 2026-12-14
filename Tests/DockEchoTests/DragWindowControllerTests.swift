import AppKit
import XCTest
@testable import DockEcho

/// A hidden copy with isolated preferences, an app bundle with no executable, a private
/// pasteboard and a synthetic AX catalog. No test sends AX actions or events to the desktop.
@MainActor
private final class DragFixture {
    let suite = "DockEcho.Drag." + UUID().uuidString
    let defaults: UserDefaults
    let host: DockController
    let privacy: PreviewPrivacy
    let copy: DockWindow
    let icons: IconsView
    let controller: DragWindowController
    let models: PinWindows
    let screen: NSScreen
    let file: URL
    let drag = FileDrag()
    var clock: TimeInterval = 10
    var held = true
    var trusted = true
    var pointer = NSPoint.zero
    var raises = [AXUIElement]()
    var opened = [[URL]]()
    var dismissed = 0

    init(_ orientation: DockOrientation = .bottom) throws {
        _ = NSApplication.shared
        screen = try XCTUnwrap(NSScreen.screens.first)
        let id = ScreenGeometry.displayID(screen)
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        // Exercise window hover independently of opening files on the icon.
        defaults.set(false, forKey: FileTrayConstants.openWithDropKey)
        defaults.set(true, forKey: "includePrimaryScreen")
        for other in NSScreen.screens.dropFirst() {
            DisplayPreferences(isEnabled: false).save(for: ScreenGeometry.displayKey(other), defaults: defaults)
        }
        privacy = PreviewPrivacy(defaults: defaults)
        let dock = SampleDock(id: id)
        var created: DockWindow?
        host = DockController(realDock: dock, defaults: defaults, cover: dock, privacy: privacy) { created = $0 }
        controller = try XCTUnwrap(host.panels.dragWindows)
        models = PinWindows(screen.frame.insetBy(dx: 80, dy: 80))
        for i in 2..<models.elements.count { models.close(i) }
        let dir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".build/" + suite)
        let package = dir.appendingPathComponent("文稿编辑器.app")
        let contents = package.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let info = ["CFBundleIdentifier": models.app.bundleID, "CFBundleName": "文稿编辑器", "CFBundlePackageType": "APPL"]
        let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try data.write(to: contents.appendingPathComponent("Info.plist"))
        file = dir.appendingPathComponent("拖动 样本.txt")
        try "此文件只交给用户选择的接收区".write(to: file, atomically: true, encoding: .utf8)
        XCTAssertTrue(drag.draggingPasteboard.writeObjects([file as NSURL]))
        let item = DockItem(id: models.app.bundleID, url: package, name: models.app.name, isRunning: true, kind: .app)
        var settings = DockSettings()
        // The simulated native Dock stays at the bottom. Only its copy changes edge.
        DisplayPreferences(orientation: orientation).save(for: ScreenGeometry.displayKey(screen), defaults: defaults)
        settings.tileSize = 48
        host.applyDockSnapshot(settings, items: [item])
        dock.ready(true)
        copy = try XCTUnwrap(created)
        let root = try XCTUnwrap(copy.contentView as? DockRootView)
        root.layoutSubtreeIfNeeded()
        icons = root.icons
        XCTAssertEqual(icons.metrics.orientation, orientation)
        controller.owner = { [models] _ in models.app }
        controller.catalog.access = models.access
        controller.catalog.access.minimized = { _ in false }
        controller.now = { [unowned self] in self.clock }
        controller.held = { [unowned self] in self.held }
        controller.pointer = { [unowned self] in self.pointer }
        controller.authorized = { [unowned self] in self.trusted }
        controller.focus = { [unowned self] in self.raises.append($0.element) }
        controller.present = { panel in XCTAssertFalse(panel.isVisible) }
        host.onDismissPreviews = { [unowned self] in self.dismissed += 1 }
        icons.openDroppedFiles = { [unowned self] urls, _ in self.opened.append(urls) }
        XCTAssertFalse(copy.isVisible)
    }

    func stop() {
        host.copiesHidden = true
        XCTAssertFalse(copy.isVisible)
        drag.draggingPasteboard.releaseGlobally()
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
    }

    func start(edge: Bool = false) -> NSDragOperation {
        let size = icons.bounds.size
        let depth = edge ? icons.metrics.shelfThickness - 1 : icons.metrics.base / 2
        let point: NSPoint
        switch icons.metrics.orientation {
        case .bottom: point = NSPoint(x: size.width / 2, y: depth)
        case .left: point = NSPoint(x: depth, y: size.height / 2)
        case .right: point = NSPoint(x: size.width - depth, y: size.height / 2)
        }
        drag.draggingLocation = icons.convert(point, to: nil)
        drag.draggingDestinationWindow = copy
        pointer = copy.convertPoint(toScreen: drag.draggingLocation)
        return icons.draggingEntered(drag)
    }

    func wait(until done: () -> Bool) {
        let end = Date().addingTimeInterval(1)
        while !done() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        XCTAssertTrue(done())
    }

    func show(edge: Bool = false) throws -> DragWindowList {
        defaults.set(true, forKey: DragWindowDefaults.enabled)
        XCTAssertEqual(start(edge: edge), defaults.openFilesOnDrop && !edge ? .copy : [])
        XCTAssertTrue(controller.active)
        for _ in 0..<4 {
            clock += defaults.dragWindowDelay / 3
            _ = icons.draggingUpdated(drag)
        }
        wait {
            _ = self.icons.draggingUpdated(self.drag)
            return self.controller.panel != nil
        }
        let panel = try XCTUnwrap(controller.panel)
        XCTAssertTrue(screen.frame.contains(panel.frame))
        let list = try XCTUnwrap(panel.contentView as? DragWindowList)
        XCTAssertEqual(list.rows.map(\.window.title), ["同名标题", "同名标题"])
        return list
    }

    func enter(_ list: DragWindowList, index: Int = 1) throws {
        icons.draggingExited(drag)
        let panel = try XCTUnwrap(controller.panel)
        drag.draggingDestinationWindow = panel
        let row = list.rowFrame(index)
        drag.draggingLocation = list.convert(NSPoint(x: row.midX, y: row.midY), to: nil)
        pointer = panel.convertPoint(toScreen: drag.draggingLocation)
        XCTAssertEqual(list.draggingEntered(drag), [])
        XCTAssertEqual(list.hovered, .window(index))
    }

    func settle(_ list: DragWindowList) {
        for _ in 0..<4 {
            clock += defaults.dragWindowDelay / 3
            XCTAssertEqual(list.draggingUpdated(drag), [])
        }
        wait {
            _ = list.draggingUpdated(self.drag)
            return !self.controller.active
        }
    }
}

@MainActor
final class DragWindowControllerTests: XCTestCase {
    func testDwellOnlyInSecondSameNamedDocumentOnceOnEachDockEdge() throws {
        for edge in [DockOrientation.bottom, .left, .right] {
            let f = try DragFixture(edge)
            defer { f.stop() }
            let original = try Data(contentsOf: f.file)
            let board = f.drag.draggingPasteboard.changeCount
            let docs = [false, true].map { right in
                let frame = f.screen.visibleFrame.divided(atDistance: f.screen.visibleFrame.width / 2,
                                                          from: right ? .maxXEdge : .minXEdge).slice.insetBy(dx: 20, dy: 40)
                let panel = NSPanel(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
                panel.title = "同名标题"
                return panel
            }
            defer { docs.forEach { $0.close() } }
            let frames = docs.map(\.frame)
            for index in docs.indices { f.models.move(index, to: frames[index]) }
            var counts = [0, 0]
            f.controller.focus = { [models = f.models] window in
                guard let index = models.elements.prefix(2).firstIndex(of: window.element) else { return XCTFail() }
                counts[index] += 1
            }
            let list = try f.show(edge: true)
            XCTAssertEqual(list.rows.map(\.frame), frames)
            XCTAssertEqual(f.dismissed, 1)
            XCTAssertEqual(counts, [0, 0])
            try f.enter(list)
            f.settle(list)
            XCTAssertEqual(counts, [0, 1])
            XCTAssertTrue(list.rows.isEmpty)
            XCTAssertNil(f.controller.panel)
            XCTAssertEqual(f.start(), [])
            for _ in 0..<8 { f.clock += 0.2; _ = f.icons.draggingUpdated(f.drag) }
            XCTAssertFalse(f.controller.active)
            XCTAssertEqual(counts, [0, 1])
            XCTAssertEqual(docs.map(\.frame), frames)
            XCTAssertTrue(docs.allSatisfy { !$0.isVisible })
            XCTAssertTrue(f.opened.isEmpty)
            XCTAssertEqual(f.drag.draggingPasteboard.changeCount, board)
            XCTAssertEqual(try Data(contentsOf: f.file), original)
        }
    }

    func testReleaseAndHandoffCannotInvokeTheIndependentOpenAction() throws {
        let f = try DragFixture()
        defer { f.stop() }
        f.defaults.set(true, forKey: FileTrayConstants.openWithDropKey)
        let list = try f.show()
        try f.enter(list)
        XCTAssertFalse(list.prepareForDragOperation(f.drag))
        XCTAssertFalse(list.performDragOperation(f.drag))
        XCTAssertTrue(f.opened.isEmpty && f.raises.isEmpty && !f.controller.active)
        f.drag.draggingSequenceNumber += 1
        XCTAssertEqual(f.start(), .copy)
        XCTAssertTrue(f.icons.performDragOperation(f.drag))
        XCTAssertEqual(f.opened, [[f.file]])
        XCTAssertFalse(f.controller.active)
        XCTAssertTrue(f.raises.isEmpty)
    }

    func testOffAndFirstDenialDoNotRearmAndFastTravelDoesNotReadWindows() throws {
        let f = try DragFixture()
        defer { f.stop() }
        f.controller.owner = { _ in XCTFail("不应查询运行进程"); return nil }
        XCTAssertFalse(f.defaults.dragWindowsEnabled)
        XCTAssertEqual(f.start(), [])
        XCTAssertFalse(f.controller.active)
        f.defaults.set(true, forKey: DragWindowDefaults.enabled)
        f.trusted = false
        XCTAssertEqual(f.start(), [])
        f.trusted = true
        _ = f.start()
        XCTAssertFalse(f.controller.active)
        f.drag.draggingSequenceNumber += 1
        _ = f.start()
        for n in 0..<8 {
            f.clock += 0.2
            f.drag.draggingLocation.x += n.isMultiple(of: 2) ? 8 : -8
            _ = f.icons.draggingUpdated(f.drag)
        }
        XCTAssertTrue(f.controller.active)
        f.icons.draggingExited(f.drag)
        XCTAssertFalse(f.controller.active)
        f.drag.draggingPasteboard.clearContents()
        let remote = try XCTUnwrap(URL(string: "https://example.invalid/sample"))
        XCTAssertTrue(f.drag.draggingPasteboard.writeObjects([remote as NSURL]))
        _ = f.start()
        XCTAssertFalse(f.controller.active)
    }

    func testInvalidationAndCancellationScrubThePanelAndOldSelection() throws {
        let cancel: [(DragFixture, DragWindowList) -> Void] = [
            { f, _ in f.defaults.set(false, forKey: DragWindowDefaults.enabled) },
            { f, _ in f.privacy.presentationProtected = true },
            { f, _ in f.privacy.paused = true },
            { f, _ in f.privacy.excludeApp(f.models.app.bundleID, true) },
            { f, _ in f.privacy.excludeDisplay(ScreenGeometry.displayKey(f.screen), true) },
            { f, _ in f.host.copiesHidden = true },
            { f, _ in f.icons.draggingEnded(f.drag) },
            { f, l in l.draggingExited(f.drag) },
            { f, l in f.held = false; _ = l.draggingUpdated(f.drag) },
            { f, l in f.trusted = false; _ = l.draggingUpdated(f.drag) },
            { f, l in f.drag.draggingSequenceNumber += 1; _ = l.draggingUpdated(f.drag) },
            { f, l in f.drag.draggingPasteboard.clearContents(); _ = l.draggingUpdated(f.drag) },
            { f, l in f.clock += 1; _ = l.draggingUpdated(f.drag) },
            { _, _ in NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didActivateApplicationNotification, object: nil) },
            { _, _ in NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: nil) },
            { _, _ in NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: nil) }
        ]
        for (index, trigger) in cancel.enumerated() {
            let f = try DragFixture()
            defer { f.stop() }
            let list = try f.show()
            try f.enter(list)
            trigger(f, list)
            XCTAssertFalse(f.controller.active, "case \(index)")
            XCTAssertTrue(list.rows.isEmpty, "case \(index)")
            XCTAssertNil(list.hovered)
            XCTAssertTrue(f.raises.isEmpty && f.opened.isEmpty)
        }
    }

    func testCloseOrMoveBeforeDwellCannotSelectItsNamesake() throws {
        for close in [true, false] {
            let f = try DragFixture()
            defer { f.stop() }
            let list = try f.show()
            try f.enter(list)
            if close { f.models.close(1) }
            else { f.models.move(1, to: f.screen.frame.offsetBy(dx: f.screen.frame.width, dy: 0)) }
            f.settle(list)
            XCTAssertTrue(f.raises.isEmpty && f.opened.isEmpty)
        }
    }

    func testLateReadAfterCancellationCannotOpenOrRaise() throws {
        let f = try DragFixture()
        defer { f.stop() }
        let started = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0)
        let done = DispatchSemaphore(value: 0)
        f.models.beforeRead = {
            started.signal()
            _ = resume.wait(timeout: .now() + 2)
            done.signal()
        }
        f.defaults.set(true, forKey: DragWindowDefaults.enabled)
        _ = f.start()
        for _ in 0..<3 { f.clock += 0.25; _ = f.icons.draggingUpdated(f.drag) }
        XCTAssertEqual(started.wait(timeout: .now() + 1), .success)
        f.icons.draggingEnded(f.drag)
        resume.signal()
        XCTAssertEqual(done.wait(timeout: .now() + 1), .success)
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        _ = f.start()
        XCTAssertFalse(f.controller.active)
        XCTAssertNil(f.controller.panel)
        XCTAssertTrue(f.raises.isEmpty && f.opened.isEmpty)
    }

    func testGapExpiresAndAChangedRowMustWaitAgain() throws {
        let f = try DragFixture()
        defer { f.stop() }
        let first = try f.show()
        f.icons.draggingExited(f.drag)
        f.clock += DragWindowDefaults.handoff + 0.01
        f.drag.draggingDestinationWindow = f.controller.panel
        XCTAssertEqual(first.draggingEntered(f.drag), [])
        XCTAssertFalse(f.controller.active)
        f.drag.draggingSequenceNumber += 1
        let list = try f.show()
        try f.enter(list, index: 0)
        for _ in 0..<2 { f.clock += 0.25; _ = list.draggingUpdated(f.drag) }
        let second = list.rowFrame(1)
        f.drag.draggingLocation = list.convert(NSPoint(x: second.midX, y: second.midY), to: nil)
        _ = list.draggingUpdated(f.drag)
        f.clock += 0.25
        _ = list.draggingUpdated(f.drag)
        XCTAssertEqual(list.hovered, .window(1))
        XCTAssertTrue(f.controller.active)
        // The last callback still names row 2; the live pointer has already moved away.
        f.pointer = .zero
        f.settle(list)
        XCTAssertTrue(f.raises.isEmpty && f.opened.isEmpty)
    }
}
