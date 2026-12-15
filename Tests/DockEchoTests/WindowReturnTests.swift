import AppKit
import Combine
import XCTest
@testable import DockEcho

/// Identical app names, no window titles and no need for live permissions.
@MainActor
private final class ReturnScene {
    let f = ShortcutFixture()
    let previews: PreviewController
    var control: WindowReturnController { previews.windowReturn }
    let first = WindowSearchApp(pid: 4210, bundleID: "test.source", name: "文稿")
    let second = WindowSearchApp(pid: 4211, bundleID: "test.target", name: "文稿")
    let elements = (1...4).map { AXUIElementCreateApplication(pid_t(-6300 - $0)) }
    var ids: [CGWindowID] = [71, 72, 73, 74]
    var members = [0, 1, 2]
    var sameApp = false
    var active = 0
    var canRead = true
    var settle = true
    var raised = [Int]()
    var activated = [Int]()
    var invalidate: (() -> Void)?
    var notices = [MoveUndoPanel]()

    init() {
        _ = NSApplication.shared
        previews = PreviewController(defaults: f.defaults)
        control.enabled = true
        control.hasAccess = { true }
        control.frontmost = { [unowned self] in owner(active) }
        control.access.pair.current = { _ in true }
        control.access.pair.focused = { [unowned self] in
            canRead && $0 == owner(active).pid ? elements[active] : nil
        }
        control.access.pair.onDesktop = { _ in true }
        control.access.pair.standard = { _ in true }
        control.access.normal = { _ in true }
        control.access.windowID = { [unowned self] in ids[index($0)] }
        control.access.windows = { [unowned self] pid in
            members.filter { owner($0).pid == pid }.map { elements[$0] }
        }
        control.access.frame = { _, _, _ in NSRect(x: 45, y: 60, width: 220, height: 120) }
        control.observe = { [unowned self] _, _, cancel in
            invalidate = cancel
            return AnyCancellable { [weak self] in self?.invalidate = nil }
        }
        control.prepare = { [unowned self] element in
            raised.append(index(element))
            if sameApp && settle { active = index(element) }
            return true
        }
        control.activate = { [unowned self] window in
            activated.append(index(window.target.element))
            if settle { active = index(window.target.element) }
            return true
        }
        control.present = { [unowned self] in notices.append($0) }
    }

    func close() {
        control.reset()
        f.cleanUp()
    }

    func index(_ element: AXUIElement) -> Int { elements.firstIndex { CFEqual($0, element) }! }
    func owner(_ index: Int) -> WindowSearchApp { sameApp || index == 0 || index == 3 ? first : second }

    @discardableResult func select(_ i: Int = 1) -> Bool {
        let target = MoveTarget(element: elements[i], pid: owner(i).pid, windowID: ids[i])
        return control.select(PairWindow(owner: owner(i), target: target))
    }

    func wait(until done: (() -> Bool)? = nil) {
        let deadline = Date().addingTimeInterval(2)
        while !(done?() ?? !control.busy) && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.004))
        }
        XCTAssertTrue(done?() ?? !control.busy)
    }

    func start() {
        XCTAssertTrue(select())
        wait()
        XCTAssertEqual(active, 1)
        XCTAssertEqual(raised, [1])
        XCTAssertNotNil(invalidate)
    }
}

@MainActor
final class WindowReturnTests: XCTestCase {
    func testExactPairReversesOnlyAfterReadbackAndSerializesRapidPresses() {
        for same in [true, false] {
            let scene = ReturnScene()
            defer { scene.close() }
            scene.sameApp = same
            scene.start()
            scene.members.reverse()
            scene.control.press()
            scene.control.press()
            scene.wait()
            XCTAssertEqual(scene.raised, [1, 0, 1])
            XCTAssertEqual(scene.activated, same ? [] : [1, 0, 1])
            XCTAssertEqual(scene.active, 1)
            XCTAssertTrue(scene.notices.isEmpty)
        }
    }

    func testDisabledSameWindowOrMissingFocusCannotObserveOrCreateAPair() {
        let scene = ReturnScene()
        defer { scene.close() }
        scene.control.enabled = false
        scene.control.access.pair.focused = { _ in XCTFail("Disabled"); return nil }
        XCTAssertFalse(scene.select())
        scene.control.press()
        XCTAssertTrue(scene.notices.isEmpty)
        scene.control.enabled = true
        scene.control.access.pair.focused = { [unowned scene] _ in scene.elements[0] }
        XCTAssertFalse(scene.select(0))
        scene.control.access.pair.focused = { _ in nil }
        XCTAssertFalse(scene.select())
        scene.control.press()
        XCTAssertNil(scene.invalidate)
        XCTAssertTrue(scene.raised.isEmpty)
        XCTAssertEqual(scene.notices.count, 1)
        XCTAssertNil(scene.notices.first?.button)
    }

    func testNoReplacementEvenWithReusedNumberOrMissingOwnerAfterFocusReturns() {
        for reason in ["replacement", "id", "process", "unlisted", "offspace", "permission", "minimized", "unknown", "third"] {
            let scene = ReturnScene()
            defer { scene.close() }
            scene.start()
            switch reason {
            case "replacement": scene.members = [3, 1]; scene.ids[3] = scene.ids[0]
            case "id": scene.ids[0] += 80
            case "process": scene.control.access.pair.current = { [unowned scene] in $0.pid != scene.first.pid }
            case "unlisted": scene.members = [0]
            case "offspace": scene.control.access.pair.onDesktop = { _ in false }
            case "permission": scene.control.hasAccess = { false }
            case "minimized": scene.control.access.normal = { _ in false }
            case "unknown": scene.canRead = false
            case "third": scene.active = 2
            default: XCTFail()
            }
            scene.control.press()
            scene.wait()
            scene.active = 1
            scene.canRead = true
            scene.control.hasAccess = { true }
            scene.control.press()
            scene.wait()
            XCTAssertNil(scene.invalidate, reason)
            XCTAssertEqual(scene.raised, [1], reason)
            XCTAssertEqual(scene.activated, [1], reason)
        }
    }

    func testSpacePrivacyPreviewAndRegistrationTransitionsRetireThePair() {
        for event in ["space", "privacy", "excluded", "paused", "registration", "preview", "changeBack"] {
            let scene = ReturnScene()
            defer { scene.close() }
            scene.start()
            let privacy = scene.previews.privacy
            switch event {
            case "space":
                NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
            case "privacy": privacy.presentationProtected = true; privacy.presentationProtected = false
            case "excluded": privacy.excludeApp(scene.first.bundleID, true); privacy.excludeApp(scene.first.bundleID, false)
            case "paused": privacy.paused = true; privacy.paused = false
            case "registration": scene.control.enabled = false; scene.control.enabled = true
            case "preview": scene.previews.isEnabled = false
            case "changeBack":
                // The third-window event arrived even though the focused member reads B again.
                scene.active = 2
                scene.invalidate?()
                scene.active = 1
            default: XCTFail()
            }
            XCTAssertNil(scene.invalidate, event)
            scene.control.press()
            scene.wait()
            XCTAssertEqual(scene.raised, [1], event)
        }
    }

    func testInterruptedSelectionCannotActivateOrOverwriteNewerPair() {
        let scene = ReturnScene()
        defer { scene.close() }
        XCTAssertTrue(scene.select())
        scene.wait { scene.raised == [1] }
        scene.control.press()
        XCTAssertTrue(scene.select(2))
        scene.wait()
        XCTAssertEqual(scene.activated, [2])
        scene.control.press()
        scene.wait()
        XCTAssertEqual(scene.raised, [1, 2, 0])
        XCTAssertEqual(scene.activated, [2, 0])
    }

    func testLostFocusOrUnconfirmedActivationNeverRetriesOrArmsAReplacement() {
        for reason in ["timeout", "unknown", "rejected", "third", "cancelled", "closed", "noObserver"] {
            let scene = ReturnScene()
            defer { scene.close() }
            if reason == "noObserver" {
                scene.control.observe = { _, _, _ in nil }
                XCTAssertFalse(scene.select())
            } else {
                scene.settle = false
                XCTAssertTrue(scene.select())
                scene.wait { !scene.raised.isEmpty }
                switch reason {
                case "unknown": scene.canRead = false
                case "rejected": scene.control.activate = { _ in false }
                case "third": scene.active = 2
                case "cancelled": scene.invalidate?()
                case "closed": scene.members = [0, 2]
                default: break
                }
                scene.control.press()
                scene.wait()
            }
            scene.active = 1
            scene.canRead = true
            scene.control.press()
            scene.wait()
            XCTAssertNil(scene.invalidate, reason)
            XCTAssertEqual(scene.raised, reason == "noObserver" ? [] : [1], reason)
            XCTAssertEqual(scene.activated, reason == "timeout" ? [1] : [], reason)
        }
    }
}

extension WindowReturnTests {
    func testOnlyTheLiveRegistrationCanUseThePairAndItNeverTravelsWithSettings() throws {
        let scene = ReturnScene()
        defer { scene.close() }
        scene.control.enabled = false
        let f = scene.f
        let keys = f.makeManager(defaults: f.defaults)
        let settings = DockEchoSettings.isolated(f.defaults, shortcuts: keys, privacy: scene.previews.privacy)
        settings.controller.previews = scene.previews
        let app = AppDelegate(settings: settings, notifications: f.center, permissionState: { (false, false) })
        _ = app.startCommands()
        defer { app.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
        let action = ShortcutAction.previousWindow
        XCTAssertNil(keys.choices[action])
        XCTAssertEqual(f.registrar.attempts, 0)
        XCTAssertFalse(scene.select())
        let initial = try JSONEncoder().encode(SettingsArchive(defaults: f.defaults))
        keys.beginRecording(action)
        keys.finishRecording(f.first)
        let press = try XCTUnwrap(f.registrar.callbacks[f.first])
        scene.start()
        f.center.post(name: .dockEchoPreviousWindowRequested, object: UUID())
        XCTAssertFalse(scene.control.busy)
        f.registrar.rejected[f.second] = .conflict
        keys.beginRecording(action)
        keys.finishRecording(f.second)
        XCTAssertTrue(keys.feedback[action]?.contains("占用") == true)
        XCTAssertEqual(keys.choices[action]?.key, f.first)
        press()
        scene.wait()
        XCTAssertEqual(scene.active, 0)
        XCTAssertEqual(try JSONEncoder().encode(SettingsArchive(defaults: f.defaults)), initial)
        let invalid = Data(#"["DockEcho",1,[["shortcutPreviousWindow",2,2304,true]]]"#.utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(SettingsArchive.self, from: invalid)) {
            XCTAssertEqual($0 as? TransferError, .field)
        }

        keys.setEnabled(false, for: action)
        XCTAssertFalse(scene.control.enabled)
        XCTAssertNil(scene.invalidate)
        keys.setEnabled(true, for: action)
        press()
        XCTAssertTrue(scene.notices.isEmpty)
        let current = try XCTUnwrap(f.registrar.callbacks[f.first])
        current()
        XCTAssertEqual(scene.notices.count, 1)
        scene.previews.privacy.presentationProtected = true
        current()
        XCTAssertFalse(scene.control.enabled)
        XCTAssertTrue(f.registrar.callbacks.isEmpty)
        scene.previews.privacy.presentationProtected = false
        keys.refreshAvailability()
        XCTAssertTrue(scene.control.enabled)
        keys.delete(action)
        XCTAssertFalse(scene.control.enabled)
        XCTAssertNil(f.defaults.data(forKey: action.rawValue))
        XCTAssertEqual(scene.raised, [1, 0])
    }
}
