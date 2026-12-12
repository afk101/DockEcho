import AppKit
import Carbon.HIToolbox
import XCTest
@testable import DockEcho

extension FolderPreviewTests {
    private func folderDefaults() throws -> UserDefaults {
        let suite = "DockEcho.FolderController." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    @MainActor func testRemovingCopyCancelsItsPendingAndPresentedFolder() throws {
        _ = NSApplication.shared
        let defaults = try folderDefaults()
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let key = ScreenGeometry.displayKey(screen)
        let dock = SampleDock(id: ScreenGeometry.displayID(screen))
        var copy: DockWindow?
        let host = DockController(realDock: dock, defaults: defaults, cover: dock) {
            if $0.displayID == dock.dockDisplay { copy = $0 }
        }
        let folder = try makeFolder()
        let anchor = NSRect(x: screen.frame.midX, y: screen.frame.minY, width: 50, height: 60)
        let target = HoverTarget(bundleID: folder.path, anchor: anchor, screen: screen, orientation: .bottom)
        let previews = PreviewController(defaults: defaults, capture: { _, _, _ in XCTFail(); return nil })
        var responses = [(Result<FolderListing?, Error>) -> Void]()
        var panels = [FolderPreviewPanel]()
        let folders = FolderPreviewController(defaults: defaults, privacy: previews.privacy, load: { _, _, _, _, reply in
            responses.append(reply)
            return Task {}
        }, present: { panels.append($0) }, mouseLocation: { NSPoint(x: anchor.midX, y: anchor.midY) })
        folders.preferences.enabled = true
        folders.preferences.delay = 0
        host.onHover = { previews.routeHover($0, folders: folders) }
        host.observeDisplayPreferences()
        host.includePrimaryScreen = true
        dock.ready(true)
        let old = try XCTUnwrap(copy)
        let stale = try XCTUnwrap(old.onHover)
        stale(.folder(folder, target))
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        let reply = try XCTUnwrap(responses.first)
        DisplayPreferences(isEnabled: false).save(for: key, defaults: defaults)
        reply(.success(FolderListing(items: [folder])))
        XCTAssertTrue(panels.isEmpty)
        XCTAssertNil(old.onHover)

        DisplayPreferences().save(for: key, defaults: defaults)
        dock.ready(true)
        let fresh = try XCTUnwrap(copy)
        XCTAssertFalse(old === fresh)
        fresh.onHover?(.folder(folder, target))
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(responses.count, 2)
        try XCTUnwrap(responses.last)(.success(FolderListing(items: [folder])))
        let panel = try XCTUnwrap(panels.last)
        stale(.other)
        XCTAssertEqual(panel.content.table.items, [folder])
        fresh.onHover?(.away)
        dock.ready(false)
        XCTAssertTrue(panel.content.table.items.isEmpty)
        XCTAssertNil(fresh.onHover)
    }

    @MainActor func testPrivacyStopsPendingReadsAndClearsDeliveredContents() throws {
        _ = NSApplication.shared
        let defaults = try folderDefaults()
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let key = ScreenGeometry.displayKey(screen)
        let anchor = NSRect(x: screen.frame.midX, y: screen.frame.minY, width: 50, height: 50)
        let target = HoverTarget(bundleID: "下载", anchor: anchor, screen: screen, orientation: .bottom)
        let folder = try makeFolder()
        let file = folder.appendingPathComponent("sample.txt")
        var received = [(Result<FolderListing?, Error>) -> Void]()
        var presented = [FolderPreviewPanel]()
        let privacy = PreviewPrivacy(defaults: defaults)
        var current: Task<Void, Never>?
        let controller = FolderPreviewController(defaults: defaults, privacy: privacy, load: { _, _, _, _, finish in
            received.append(finish)
            let task = Task { try? await Task.sleep(nanoseconds: 5_000_000_000); return }
            current = task
            return task
        }, present: { presented.append($0) }, mouseLocation: { NSPoint(x: anchor.midX, y: anchor.midY) })
        controller.preferences.enabled = true
        controller.preferences.delay = 0
        func hover() {
            controller.hover(.folder(folder, target))
            RunLoop.main.run(until: Date().addingTimeInterval(0.04))
        }
        privacy.paused = true
        hover()
        XCTAssertTrue(received.isEmpty)
        privacy.paused = false
        controller.hover(.away)
        hover()
        let late = try XCTUnwrap(received.last)
        privacy.excludeDisplay(key, true)
        XCTAssertTrue(try XCTUnwrap(current).isCancelled)
        privacy.excludeDisplay(key, false)
        late(.success(FolderListing(items: [file])))
        XCTAssertTrue(presented.isEmpty, "Unpausing must not re-admit an old listing")
        controller.hover(.other)
        hover()
        try XCTUnwrap(received.last)(.success(FolderListing(items: [file])))
        let panel = try XCTUnwrap(presented.last)
        XCTAssertEqual(panel.content.table.items, [file])
        privacy.presentationProtected = true
        XCTAssertTrue(panel.content.table.items.isEmpty)
        let initialCount = received.count
        hover()
        XCTAssertEqual(received.count, initialCount)
        privacy.presentationProtected = false
        XCTAssertTrue(panel.content.table.items.isEmpty)
        controller.hover(.other)
        hover()
        let oldListing = try XCTUnwrap(received.last)
        XCTAssertEqual(received.count, initialCount + 1)
        privacy.presentationProtected = true
        XCTAssertTrue(try XCTUnwrap(current).isCancelled)
        privacy.presentationProtected = false
        oldListing(.success(FolderListing(items: [folder.appendingPathComponent("保密-731.txt")])))
        XCTAssertTrue(panel.content.table.items.isEmpty)
        XCTAssertEqual(presented.count, 1)
        controller.hover(.other)
        hover()
        try XCTUnwrap(received.last)(.success(FolderListing(items: [file])))
        XCTAssertEqual(panel.content.table.items, [file])
        privacy.paused = true
        XCTAssertTrue(panel.content.table.items.isEmpty)
        XCTAssertFalse(panel.isVisible)
    }

    @MainActor func testLateResultsCannotFollowSwitchExitOrDisable() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let anchor = NSRect(x: screen.frame.midX, y: screen.frame.minY, width: 60, height: 64)
        let target = HoverTarget(bundleID: "下载", anchor: anchor, screen: screen, orientation: .bottom)
        let a = try makeFolder(), b = try makeFolder()
        let left = a.appendingPathComponent("同名.txt"), right = b.appendingPathComponent("同名.txt")
        let defaults = try folderDefaults()
        var pointer = NSPoint(x: anchor.midX, y: anchor.midY)
        var completions = [(Result<FolderListing?, Error>) -> Void]()
        var shown = [FolderPreviewPanel]()
        var started: XCTestExpectation?
        let controller = FolderPreviewController(defaults: defaults, privacy: PreviewPrivacy(defaults: defaults), load: { _, sort, hidden, preview, finish in
            XCTAssertFalse(preview)
            XCTAssertEqual(sort, .modified)
            XCTAssertTrue(hidden)
            completions.append(finish)
            started?.fulfill()
            return Task {}
        }, present: { shown.append($0) }, perform: { _, _ in XCTFail("unexpected action"); return false },
           mouseLocation: { pointer })
        let preferences = controller.preferences
        preferences.delay = 0
        controller.hover(.folder(a, target))
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        XCTAssertTrue(completions.isEmpty)
        preferences.enabled = true
        preferences.delay = 0.15
        preferences.sort = .modified
        preferences.showHidden = true
        controller.hover(.folder(a, target))
        RunLoop.main.run(until: Date().addingTimeInterval(0.03))
        XCTAssertTrue(completions.isEmpty)
        controller.hover(.away)
        RunLoop.main.run(until: Date().addingTimeInterval(0.16))
        XCTAssertTrue(completions.isEmpty)
        preferences.delay = 0
        func begin(_ folder: URL) throws -> (Result<FolderListing?, Error>) -> Void {
            let waitForLoad = expectation(description: "read started")
            started = waitForLoad
            controller.hover(.folder(folder, target))
            wait(for: [waitForLoad], timeout: 2)
            return try XCTUnwrap(completions.last)
        }
        let old = try begin(a)
        let latest = try begin(b)
        latest(.success(FolderListing(items: [right])))
        old(.success(FolderListing(items: [left])))
        let panel = try XCTUnwrap(shown.last)
        XCTAssertEqual(panel.content.table.items, [right])
        XCTAssertEqual(shown.count, 1)
        controller.hover(.app(target))
        XCTAssertTrue(panel.content.table.items.isEmpty)
        let lateApp = try begin(a)
        controller.hover(.app(target))
        lateApp(.success(FolderListing(items: [left])))
        let lateExit = try begin(b)
        controller.hover(.away)
        lateExit(.failure(CocoaError(.fileReadNoPermission)))
        let lateDisabled = try begin(a)
        preferences.enabled = false
        lateDisabled(.success(FolderListing(items: [left])))
        XCTAssertEqual(shown.count, 1)
        XCTAssertTrue(panel.content.table.items.isEmpty)
        XCTAssertFalse(FolderPreviewPreferences(defaults: defaults).enabled)

        preferences.enabled = true
        try begin(b)(.success(FolderListing(items: [right])))
        XCTAssertEqual(panel.content.table.items, [right])
        preferences.enabled = false
        XCTAssertTrue(panel.content.table.items.isEmpty)
        preferences.enabled = true
        try begin(a)(.success(nil))   // pinned file, not a directory
        XCTAssertEqual(shown.count, 2)
        try begin(b)(.failure(CocoaError(.fileReadNoPermission)))
        XCTAssertTrue(panel.content.subviews.compactMap { $0 as? NSTextField }.contains {
            !$0.isHidden && $0.stringValue == "无法读取此文件夹"
        })
        controller.hover(.other)
        try begin(a)(.success(FolderListing(items: [left])))
        pointer = NSPoint(x: panel.frame.midX, y: panel.frame.midY)
        controller.hover(.away)
        RunLoop.main.run(until: Date().addingTimeInterval(0.35))
        XCTAssertEqual(panel.content.table.items, [left])
        pointer = NSPoint(x: screen.frame.maxX, y: screen.frame.maxY)
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        XCTAssertTrue(panel.content.table.items.isEmpty)
        XCTAssertEqual(shown.count, 4)
        XCTAssertFalse(panel.isVisible)
    }

    @MainActor func testCopyThroughRealListingAndReceiverOnAllEdges() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let defaults = try folderDefaults()
        let folder = try makeFolder()
        let older = folder.appendingPathComponent("A.txt")
        let latest = folder.appendingPathComponent("Z.txt")
        try Data().write(to: older)
        try Data().write(to: folder.appendingPathComponent(".secret"))
        // Include filesystems whose added-to-directory timestamps have second precision.
        RunLoop.main.run(until: Date().addingTimeInterval(1.05))
        try Data().write(to: latest)
        let dock = DockWindow()
        let root = try XCTUnwrap(dock.contentView as? DockRootView)
        let item = DockItem(id: folder.path, url: folder, name: "下载", isRunning: false, kind: .folder)
        var pointer = NSPoint.zero
        var panel: FolderPreviewPanel?
        var shown: XCTestExpectation?
        var action: XCTestExpectation?
        var commands: [FolderCommand] = []
        let controller = FolderPreviewController(defaults: defaults, privacy: PreviewPrivacy(defaults: defaults), present: {
            panel = $0
            shown?.fulfill()
        }, perform: { command, url in
            XCTAssertEqual(url.standardizedFileURL, latest)
            commands.append(command)
            action?.fulfill()
            return true
        }, mouseLocation: { pointer })
        controller.preferences.enabled = true
        controller.preferences.delay = 0
        dock.onHover = controller.hover
        dock.onIconClick = controller.hideNow
        for edge in [DockOrientation.bottom, .left, .right] {
            dock.update(items: [item], settings: DockSettings(orientation: edge), on: screen)
            root.layoutSubtreeIfNeeded()
            let bounds = root.icons.bounds
            let depth = root.icons.metrics.shelfThickness / 2
            let point = edge == .bottom ? NSPoint(x: bounds.midX, y: depth)
                : NSPoint(x: edge == .left ? depth : bounds.maxX - depth, y: bounds.midY)
            let local = root.icons.convert(point, to: nil)
            pointer = dock.convertPoint(toScreen: local)
            let move = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: local, modifierFlags: [],
                timestamp: 0, windowNumber: dock.windowNumber, context: nil, eventNumber: 1, clickCount: 0, pressure: 0))
            let appeared = expectation(description: "show \(edge)")
            shown = appeared
            root.icons.mouseMoved(with: move)
            wait(for: [appeared], timeout: 3)
            let popover = try XCTUnwrap(panel)
            XCTAssertFalse(popover.isVisible)
            XCTAssertTrue(screen.visibleFrame.contains(popover.frame))
            let table = popover.content.table
            XCTAssertEqual(table.items.map(\.standardizedFileURL), [latest, older])
            if edge == .right {
                // Mouse-down dismisses before the ordinary Dock activation on mouse-up.
                root.icons.mouseDown(with: try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: local,
                    modifierFlags: [], timestamp: 0, windowNumber: dock.windowNumber, context: nil,
                    eventNumber: 2, clickCount: 1, pressure: 1)))
            } else {
                let received = expectation(description: "receive \(edge)")
                action = received
                table.selectVisibleRow()
                table.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
                    modifierFlags: edge == .left ? [.command] : [], timestamp: 0, windowNumber: popover.windowNumber,
                    context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false,
                    keyCode: UInt16(kVK_Return))))
                wait(for: [received], timeout: 2)
            }
            XCTAssertTrue(table.items.isEmpty)
            root.icons.resetHover()
        }
        XCTAssertEqual(commands, [.open, .reveal])
        XCTAssertTrue(FileManager.default.fileExists(atPath: latest.path))
    }
}
