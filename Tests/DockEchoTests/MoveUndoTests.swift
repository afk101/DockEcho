import AppKit
import XCTest
@testable import DockEcho

@MainActor
final class MoveUndoTests: XCTestCase {
    func testNoRecordBeforeReadbackAndUnsuccessfulRequestsDoNotReplaceSuccess() throws {
        let host = UndoHost()
        let ticket = try host.begin()
        host.complete(ticket)
        XCTAssertNil(host.undo.notice)
        let number = try host.available()
        let later = try host.begin()
        let f = host.f
        later.completed(f.target, before: f.before, after: f.before, at: host.time)
        later.completed(f.target, before: f.after.offsetBy(dx: 2, dy: 0), after: f.after, at: host.time)
        XCTAssertEqual(host.undo.notice, .available(number))
        host.undo.undo(number)
        host.undo.undo(number)
        try host.wait { host.undo.notice == .restored }
        XCTAssertEqual(host.frame, f.before)
        XCTAssertEqual(host.writes, 2)
        host.complete(ticket)
        host.undo.undo(number)
        XCTAssertEqual(host.undo.notice, .restored)
    }

    func testTwoQuickMovesLateCompletionAndStaleButtonNeverRetarget() throws {
        let host = UndoHost()
        let first = try host.begin()
        host.complete(first)
        let old = try host.available()
        let slow = try host.begin(), newest = try host.begin()
        let secondStart = host.f.before.offsetBy(dx: 25, dy: 5)
        newest.completed(host.f.target, before: secondStart, after: host.f.after, at: host.time)
        let current = try host.available()
        XCTAssertNotEqual(old, current)
        host.complete(slow)
        host.undo.undo(old)
        XCTAssertEqual(host.undo.notice, .available(current))
        host.undo.undo(current)
        try host.wait { host.undo.notice == .restored }
        host.complete(slow)
        XCTAssertEqual(host.frame, secondStart)
        XCTAssertEqual(host.writes, 2)
        XCTAssertEqual(host.undo.notice, .restored)
    }

    func testStaleAXReadCannotPublishAfterSuccessfulNewerMove() throws {
        let host = UndoHost()
        let blocked = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0)
        host.intercept = {
            blocked.signal()
            XCTAssertEqual(resume.wait(timeout: .now() + 2), .success)
        }
        host.complete(try host.begin())
        XCTAssertEqual(blocked.wait(timeout: .now() + 1), .success)
        let second = try host.begin()
        host.complete(second)
        resume.signal()
        _ = try host.available()
        XCTAssertEqual(host.offers, 1)
    }

    func testInvalidAtPublicationClosedOrDifferentActualFrameNeverOffered() throws {
        for frame in [nil, TransferSample().after.offsetBy(dx: 0, dy: 1)] {
            let host = UndoHost()
            host.frame = frame
            let read = DispatchSemaphore(value: 0)
            host.intercept = { read.signal() }
            host.complete(try host.begin())
            XCTAssertEqual(read.wait(timeout: .now() + 1), .success)
            RunLoop.main.run(until: Date().addingTimeInterval(0.04))
            XCTAssertNil(host.undo.notice)
            XCTAssertEqual(host.offers, 0)
        }
    }

    func testClosedManuallyChangedOrDraggingFailsWithoutWriting() throws {
        for cause in ["close", "move", "resize", "drag"] {
            let host = UndoHost()
            host.complete(try host.begin())
            let number = try host.available()
            switch cause {
            case "close": host.frame = nil
            case "move": host.frame = host.f.after.offsetBy(dx: 1, dy: 0)
            case "resize": host.frame?.size.width -= 1
            default: host.idle = false
            }
            host.undo.undo(number)
            try host.wait { host.undo.notice == .invalidWindow }
            XCTAssertEqual(host.writes, 0)
        }
    }

    func testDeadlineStartsAtActualMoveAndAlsoCheckedImmediatelyBeforeWriting() throws {
        let host = UndoHost()
        XCTAssertEqual(host.defaults.moveUndoDuration, 10)
        host.defaults.set(999, forKey: MoveUndoDefaults.duration)
        XCTAssertEqual(host.defaults.moveUndoDuration, 10)
        host.defaults.set(5, forKey: MoveUndoDefaults.duration)
        host.complete(try host.begin())
        let number = try host.available()
        host.time += 5
        host.undo.undo(number)
        XCTAssertEqual(host.undo.notice, .expired)
        XCTAssertEqual(host.writes, 0)

        let delayed = try host.begin()
        host.complete(delayed, lag: 5)
        XCTAssertNil(host.undo.notice)
        host.complete(try host.begin())
        let next = try host.available()
        let blocked = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0)
        host.intercept = {
            blocked.signal()
            XCTAssertEqual(resume.wait(timeout: .now() + 2), .success)
        }
        host.undo.undo(next)
        XCTAssertEqual(blocked.wait(timeout: .now() + 1), .success)
        host.time += 5
        resume.signal()
        try host.wait { host.undo.notice == .expired }
        XCTAssertEqual(host.writes, 0)
    }

    func testDisconnectedDisplayGivesReasonAndNeverWrites() throws {
        let host = UndoHost()
        host.complete(try host.begin())
        let number = try host.available()
        host.screens.removeLast()
        host.undo.undo(number)
        XCTAssertEqual(host.undo.notice, .invalidDisplay)
        XCTAssertEqual(host.writes, 0)
    }

    func testDisabledPausedExcludedMirroredOrOtherSpaceInvalidatesOutstandingRequests() throws {
        for cause in ["disable", "pause", "app", "source", "destination", "mirror", "space"] {
            let host = UndoHost()
            host.complete(try host.begin())
            let number = try host.available()
            let pending = try host.begin()
            switch cause {
            case "disable":
                host.defaults.set(false, forKey: MoveUndoDefaults.enabled)
                XCTAssertNil(host.undo.request(to: 2))
                host.defaults.set(true, forKey: MoveUndoDefaults.enabled)
            case "pause": host.privacy.paused = true
            case "app": host.privacy.excludeApp("org.sample.app", true)
            case "source": host.privacy.excludeDisplay("source", true)
            case "destination": host.privacy.excludeDisplay("destination", true)
            case "mirror": host.privacy.hideMirrors = true
            default: NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
            }
            host.undo.undo(number)
            host.complete(pending)
            if cause != "disable" && cause != "space" { host.complete(try host.begin()) }
            RunLoop.main.run(until: Date().addingTimeInterval(0.03))
            XCTAssertNil(host.undo.notice, cause)
            XCTAssertEqual(host.writes, 0)
        }
    }
}

final class UndoHost {
    let f = TransferSample()
    private let suite = "DockEcho.MoveUndo." + UUID().uuidString
    lazy var defaults = UserDefaults(suiteName: suite)!
    lazy var screens = f.displays
    lazy var privacy = PreviewPrivacy(defaults: defaults) { [unowned self] check in
        screens.map { display in
            PreviewPrivacyDisplay(id: display.key, name: "屏幕",
                frame: ScreenGeometry.cocoa(fromQuartz: display.frame, primaryHeight: f.destination.frame.height),
                mirrored: check && display == f.source)
        }
    }
    var time: TimeInterval = 100
    var idle = true
    var frame: CGRect? = TransferSample().after
    var writes = 0
    var offers = 0
    var intercept: (() -> Void)?
    lazy var undo: MoveUndo = {
        let access = MoveWindowAccess(read: { [weak self] _ in
            guard let self else { return nil }
            XCTAssertFalse(Thread.isMainThread)
            // Block only the next read. A capability check can require another readback.
            let once = self.intercept
            self.intercept = nil
            once?()
            return self.frame
        }, canResize: { _ in true }, position: { [weak self] _, point in
            guard let self else { return false }
            self.writes += 1; self.frame?.origin = point; return true
        }, size: { [weak self] _, size in
            guard let self else { return false }
            self.writes += 1; self.frame?.size = size; return true
        })
        let undo = MoveUndo(defaults: defaults, privacy: privacy, displays: { [unowned self] in screens },
                            access: access, bundleID: { _ in "org.sample.app" },
                            idle: { [unowned self] in idle }, now: { [unowned self] in time })
        undo.changed = { [unowned self] notice, _ in if case .available = notice { offers += 1 } }
        return undo
    }()

    func begin() throws -> MoveUndo.Request { try XCTUnwrap(undo.request(to: 2)) }

    func complete(_ ticket: MoveUndo.Request, lag: TimeInterval = 0) {
        ticket.completed(f.target, before: f.before, after: f.after, at: time - lag)
    }

    func wait(_ condition: () -> Bool) throws {
        let end = Date().addingTimeInterval(1.5)
        while !condition() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        _ = try XCTUnwrap(condition() ? true : nil)
    }

    func available() throws -> UInt64 {
        try wait { if case .available = undo.notice { return true }; return false }
        guard case .available(let number) = undo.notice else { throw CocoaError(.coderValueNotFound) }
        return number
    }

    deinit {
        // Removing the suite posts a settings change synchronously. Detach the simulated UI first.
        undo.changed = nil
        undo.reset()
        defaults.removePersistentDomain(forName: suite)
    }
}
