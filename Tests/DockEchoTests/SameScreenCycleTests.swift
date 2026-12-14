import AppKit
import XCTest
@testable import DockEcho

/// A and B intentionally have identical bounds. C is on another screen.
private final class CycleWindows {
    let owner = WindowSearchApp(pid: 4812, bundleID: "test.bundle", name: "同名")
    let elements = (1...4).map { AXUIElementCreateApplication(pid_t(-5000 - $0)) }
    var ids: [CGWindowID] = [21, 22, 23, 24]
    var frames = [0, 0, 900, 0].map { NSRect(x: $0 + 40, y: 80, width: 320, height: 200) }
    var listed = [2, 1, 0]
    var focus = 0
    var raises = [Int]()
    var readbacks = 0
    var stillRunning = true
    var settle = true

    func index(_ element: AXUIElement) -> Int {
        elements.firstIndex(where: { CFEqual(element, $0) })!
    }

    func access() -> SameScreenCycleAccess {
        var access = SameScreenCycleAccess()
        access.pair.current = { [self] in stillRunning && $0.pid == owner.pid }
        access.pair.focused = { [self] pid in
            if !raises.isEmpty { readbacks += 1 }
            return pid == owner.pid ? elements[focus] : nil
        }
        access.windows = { [self] pid in pid == owner.pid ? listed.map { elements[$0] } : nil }
        access.frame = { [self] element, pid, _ in pid == owner.pid ? frames[index(element)] : nil }
        access.windowID = { [self] in ids[index($0)] }
        access.pair.standard = { _ in true }
        access.pair.onDesktop = { _ in true }
        access.normal = { _ in true }
        access.pair.windows.read = { _ in XCTFail("Visibility does not require movability"); return nil }
        return access
    }

    func raise(_ element: AXUIElement) -> Bool {
        let target = index(element)
        raises.append(target)
        if settle { focus = target }
        return true
    }
}

@MainActor
final class SameScreenCycleTests: XCTestCase {
    private let action = ShortcutAction.cycleSameScreen
    private let screens: [MoveDisplay] = (0...1).map {
        let frame = CGRect(x: $0 * 900, y: 0, width: 900, height: 650)
        return MoveDisplay(id: UInt32($0 + 1), key: "sample\($0)", frame: frame, visible: frame)
    }

    private func exercise(_ body: (CycleWindows, SameScreenCycleController, PreviewPrivacy,
                                   DockEchoShortcuts, () -> Void) throws -> Void) throws {
        _ = NSApplication.shared
        let f = ShortcutFixture(), w = CycleWindows()
        defer { f.cleanUp() }
        let keys = DockEchoShortcuts(defaults: f.defaults, registrar: f.registrar, notifications: f.center) {
            XCTFail("A pointer on the right must never be sampled")
            return 2
        }
        let privacy = PreviewPrivacy(defaults: f.defaults) { [screens] _ in
            screens.map { PreviewPrivacyDisplay(id: $0.key, name: $0.key, frame: $0.frame) }
        }
        let settings = DockEchoSettings.isolated(f.defaults, shortcuts: keys, privacy: privacy)
        let app = AppDelegate(settings: settings, notifications: f.center, permissionState: { (false, false) })
        _ = app.startCommands()
        defer { app.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
        let controller = app.sameScreenCycle
        controller.frontmost = { w.owner }
        controller.displays = { [screens] in screens }
        controller.independent = { _ in true }
        controller.hasAccess = { true }
        controller.idle = { true }
        controller.access = w.access()
        controller.raise = w.raise
        keys.beginRecording(action)
        keys.finishRecording(f.first)
        let press = try XCTUnwrap(f.registrar.callbacks[f.first])
        f.center.post(name: .dockEchoCycleSameScreenRequested, object: UUID())
        XCTAssertFalse(controller.busy)
        try body(w, controller, privacy, keys, press)
        wait { !controller.busy }
    }

    private func wait(_ ready: () -> Bool) {
        let end = Date().addingTimeInterval(2)
        while !ready() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        XCTAssertTrue(ready())
    }

    func testOptInConflictFailedSaveRetiredKeysAndV1Boundary() throws {
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let domain = try XCTUnwrap(ReadOnlyShortcutDefaults(suiteName: f.suite))
        let keys = f.makeManager(defaults: domain)
        keys.start()
        defer { keys.stop() }
        XCTAssertNil(keys.choices[action])
        XCTAssertEqual(f.registrar.attempts, 0)
        let archive = try JSONEncoder().encode(SettingsArchive(defaults: domain))
        keys.beginRecording(action)
        keys.finishRecording(f.first)
        let first = try XCTUnwrap(f.registrar.callbacks[f.first])
        let stored = try XCTUnwrap(domain.data(forKey: action.rawValue))
        f.registrar.rejected[f.second] = .conflict
        keys.beginRecording(action)
        keys.finishRecording(f.second)
        XCTAssertTrue(keys.feedback[action]?.contains("占用") == true)
        f.registrar.rejected[f.second] = nil
        domain.blocked = true
        keys.beginRecording(action)
        keys.finishRecording(f.second)
        keys.setEnabled(false, for: action)
        keys.delete(action)
        XCTAssertEqual(keys.feedback[action], ShortcutConstants.saveFailedActive)
        XCTAssertEqual(domain.data(forKey: action.rawValue), stored)
        XCTAssertEqual(Set(f.registrar.callbacks.keys), [f.first])
        XCTAssertEqual(try JSONEncoder().encode(SettingsArchive(defaults: domain)), archive)
        XCTAssertEqual(TransferFormat.shortcuts, [.toggleCopies, .openFileTray, .openWindowSearch])
        let forged = Data(#"["DockEcho",1,[["shortcutCycleSameScreen",2,2304,true]]]"#.utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(SettingsArchive.self, from: forged)) {
            XCTAssertEqual($0 as? TransferError, .field)
        }
        domain.blocked = false
        var requests = 0
        let token = f.center.publisher(for: .dockEchoCycleSameScreenRequested).sink { _ in requests += 1 }
        defer { token.cancel() }
        first()
        keys.beginRecording(action)
        domain.set(true, forKey: PreviewPrivacyKeys.paused)
        first()
        XCTAssertNil(keys.recording)
        XCTAssertTrue(f.registrar.callbacks.isEmpty)
        domain.set(false, forKey: PreviewPrivacyKeys.paused)
        keys.refreshAvailability()
        first()
        XCTAssertEqual(requests, 1)
        let restored = try XCTUnwrap(f.registrar.callbacks[f.first])
        restored()
        keys.delete(action)
        restored()
        XCTAssertEqual(requests, 2)
        XCTAssertNil(domain.data(forKey: action.rawValue))
    }

    func testPrivacyAndPermissionGatesComeBeforeAnyAXRead() throws {
        for gate in ["permission", "app", "presentation", "paused", "dragging"] {
            try exercise { w, controller, privacy, _, press in
                controller.access.pair.focused = { _ in XCTFail(gate); return nil }
                switch gate {
                case "permission": controller.hasAccess = { false }
                case "app": privacy.excludeApp(w.owner.bundleID, true)
                case "presentation": privacy.presentationProtected = true
                case "paused": privacy.paused = true
                default: controller.idle = { false }
                }
                press()
                XCTAssertFalse(controller.busy)
                XCTAssertTrue(w.raises.isEmpty)
            }
        }
    }

    func testExactFocusSkipsOtherScreenAndIgnoresAXReordering() throws {
        try exercise { w, controller, _, _, press in
            let original = w.frames
            for expected in [1, 0] {
                press()
                press()
                w.listed.reverse()
                wait { !controller.busy }
                XCTAssertEqual(w.focus, expected)
            }
            XCTAssertEqual(w.raises, [1, 0])
            w.listed = [3, 0, 2, 1]
            for expected in [1, 3, 0] {
                press()
                wait { !controller.busy }
                XCTAssertEqual(w.focus, expected)
                w.listed = [expected] + w.listed.filter { $0 != expected }
            }
            w.focus = 1
            press()
            wait { !controller.busy }
            XCTAssertEqual(w.raises, [1, 0, 1, 3, 0, 3])
            XCTAssertEqual(w.frames, original)
        }
    }

    func testOneOrUncertainMemberNeverRaises() throws {
        for fault in ["one", "alone", "minimized", "dialog", "fullScreen", "unknown", "occludedOffSpace",
                      "noID", "aliasID", "sourceID", "sourceMissing", "sourceHidden", "sourceSpans", "spans",
                      "frame", "duplicate", "unknownList", "mirror", "overlap", "ambiguous", "protected"] {
            try exercise { w, controller, privacy, _, press in
                switch fault {
                case "one": w.listed = [0]
                case "alone": w.listed = [0, 2]
                case "minimized": controller.access.normal = { w.index($0) != 1 }
                case "dialog": controller.access.pair.standard = { w.index($0) != 1 }
                case "fullScreen": controller.access.normal = { w.index($0) != 0 }
                case "unknown": controller.access.pair.onDesktop = { _ in false }
                case "occludedOffSpace": controller.access.pair.onDesktop = { w.index($0.element) != 1 }
                case "noID": w.ids[1] = 0
                case "aliasID": w.ids[1] = w.ids[0]
                case "sourceID": w.ids[0] = 0
                case "sourceMissing": w.listed = [1, 2, 3]
                case "sourceHidden": controller.access.pair.onDesktop = { w.index($0.element) != 0 }
                case "sourceSpans": w.frames[0].origin.x = 800
                case "spans": w.frames[1].origin.x = 800
                case "frame": w.frames[1] = .zero
                case "duplicate": w.listed.append(1)
                case "unknownList": controller.access.windows = { _ in nil }
                case "mirror": controller.independent = { _ in false }
                case "overlap": controller.displays = { [screens] in
                    [screens[0], MoveDisplay(id: 3, key: "other", frame: screens[0].frame, visible: screens[0].visible)]
                }
                case "ambiguous": controller.displays = { [screens] in [screens[0], screens[0]] }
                case "protected": privacy.excludeDisplay(screens[0].key, true)
                default: XCTFail(fault)
                }
                press()
                wait { !controller.busy }
                XCTAssertTrue(w.raises.isEmpty, fault)
            }
        }
    }

    func testQueuedPressCannotBeRetargetedOrRevived() throws {
        for fault in ["focus", "relaunch", "otherPID", "closed", "replacement", "added", "sourceChanged",
                      "moved", "space", "sleep", "screens", "rearranged", "permission", "paused", "private",
                      "display", "presentation", "expired", "retired"] {
            try exercise { w, controller, privacy, keys, press in
                press()
                XCTAssertTrue(controller.busy, fault)
                switch fault {
                case "focus": w.focus = 2
                case "relaunch": w.stillRunning = false
                case "otherPID":
                    controller.frontmost = { WindowSearchApp(pid: 4813, bundleID: w.owner.bundleID, name: w.owner.name) }
                case "closed": w.listed = [0, 2]
                case "replacement": w.listed = [0, 2, 3]; w.ids[3] = w.ids[1]
                case "added": w.listed.append(3)
                case "sourceChanged": w.ids[0] += 12
                case "moved": w.frames[0].origin.y += 1
                case "space": NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
                case "sleep": NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.willSleepNotification, object: nil)
                case "screens": NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
                case "rearranged": controller.displays = { [screens] in screens.reversed() }
                case "permission": controller.hasAccess = { false }
                case "paused": privacy.paused = true; privacy.paused = false
                case "private": privacy.excludeApp(w.owner.bundleID, true)
                case "display": privacy.excludeDisplay(screens[0].key, true)
                case "presentation": privacy.presentationProtected = true; privacy.presentationProtected = false
                case "expired": controller.now = { .infinity }
                case "retired":
                    keys.setEnabled(false, for: action)
                    keys.setEnabled(true, for: action)
                    press()
                default: XCTFail(fault)
                }
                wait { !controller.busy }
                XCTAssertTrue(w.raises.isEmpty, fault)
            }
        }
    }

    func testLastMinuteLossOfTargetNeverFallsThroughToTheThirdLocalWindow() throws {
        try exercise { w, controller, _, _, press in
            w.listed.append(3)
            var checks = 0
            controller.access.pair.onDesktop = { target in
                if w.index(target.element) != 1 { return true }
                checks += 1
                return checks == 1
            }
            press()
            wait { !controller.busy }
            XCTAssertEqual(checks, 2)
            XCTAssertTrue(w.raises.isEmpty)
        }
    }

    func testRepeatedPressWaitsForReadbackAndNeverOverrulesUser() throws {
        for outcome in ["target", "user", "lost", "permission", "protected", "disabled", "timeout", "rejected"] {
            try exercise { w, controller, privacy, keys, press in
                w.settle = false
                if outcome == "rejected" { controller.raise = { _ = w.raise($0); return false } }
                press()
                wait { w.readbacks > 0 }
                XCTAssertTrue(controller.busy)
                for _ in 0..<4 { press() }
                switch outcome {
                case "target", "rejected": w.focus = 1
                case "user": w.focus = 2
                case "lost": w.listed.removeAll { $0 == 1 }
                case "permission": controller.hasAccess = { false }
                case "protected": privacy.presentationProtected = true
                case "disabled": keys.setEnabled(false, for: action)
                default: break
                }
                wait { !controller.busy }
                XCTAssertEqual(w.raises, [1], outcome)
                if outcome == "user" { XCTAssertEqual(w.focus, 2) }
            }
        }
    }
}
