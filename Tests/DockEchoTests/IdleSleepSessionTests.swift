import AppKit
import XCTest
@testable import DockEcho

@MainActor
final class IdleSleepSessionTests: XCTestCase {
    func testOnlyMenuPreferencesPersistAndInvalidMinutesFallBackWithoutRewriting() throws {
        let suite = "DockEcho.IdleSleepSession." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertFalse(defaults.idleSleepMenuEnabled)
        XCTAssertEqual(defaults.idleSleepMinutes, 30)
        XCTAssertEqual(IdleSleepDefaults.minutes, [15, 30, 60, 120])
        defaults.set(true, forKey: IdleSleepDefaults.enabled)
        for minutes in [0, 15, 30, 60, 120, 121, -1, Int.max] {
            defaults.set(minutes, forKey: IdleSleepDefaults.duration)
            let reader = try XCTUnwrap(UserDefaults(suiteName: suite))
            XCTAssertTrue(reader.idleSleepMenuEnabled)
            XCTAssertEqual(reader.idleSleepMinutes, [15, 30, 60, 120].contains(minutes) ? minutes : 30)
            XCTAssertEqual(reader.integer(forKey: IdleSleepDefaults.duration), minutes)
        }
    }

    func testEachSessionHasOneBoundedIDAndOnlyReleasesItOnce() throws {
        var durations = [TimeInterval]()
        var releases = [UInt32]()
        let session = IdleSleepSession(create: { durations.append($0); return UInt32(durations.count) },
                                       release: { releases.append($0); return true })
        XCTAssertEqual(session.state, .idle)
        for minutes in [15, 30, 60, 120, 0] {
            session.start(minutes: minutes)
            let initial = session.state
            guard case .active(let until) = initial else { return XCTFail("Expected active session") }
            XCTAssertEqual(until.timeIntervalSinceNow, try XCTUnwrap(durations.last), accuracy: 1)
            session.start(minutes: 120)
            XCTAssertEqual(session.state, initial)
            session.stop()
            session.stop()
            XCTAssertEqual(session.state, .idle)
        }
        XCTAssertEqual(durations, [900, 1800, 3600, 7200, 1800])
        XCTAssertEqual(releases, [1, 2, 3, 4, 5])
    }

    func testFailedCreateAndReleaseNeverAdvertiseAnActiveSessionOrLoseTheOwnedID() {
        var ids: [UInt32?] = [nil, 0, 42]
        var releases = [UInt32]()
        let session = IdleSleepSession(create: { _ in ids.removeFirst() },
                                       release: { releases.append($0); return releases.count > 1 })
        for _ in 0..<2 {
            session.start(minutes: 30)
            XCTAssertEqual(session.state, .startFailed)
            session.stop()
            XCTAssertTrue(releases.isEmpty)
        }
        session.start(minutes: 30)
        session.stop()
        XCTAssertEqual(session.state, .stopFailed)
        session.start(minutes: 60)
        XCTAssertEqual(session.state, .stopFailed)
        session.stop()
        XCTAssertEqual(session.state, .idle)
        XCTAssertEqual(releases, [42, 42])
    }

    func testExpiryAlsoRunsWhileTrackingAndAnOldTimerCannotEndANewerSession() {
        _ = NSApplication.shared
        var ids: [UInt32] = [1, 2]
        var releases = [UInt32]()
        let session = IdleSleepSession(secondsPerMinute: 0.004, create: { _ in ids.removeFirst() },
                                       release: { releases.append($0); return true })
        var expiries = 0
        session.didExpire = { expiries += 1 }
        session.start(minutes: 15)
        session.stop()
        session.start(minutes: 30)
        guard case .active(let end) = session.state else { return XCTFail("Expected replacement session") }
        let limit = Date().addingTimeInterval(2)
        while expiries == 0, Date() < limit {
            _ = RunLoop.main.run(mode: .eventTracking, before: Date().addingTimeInterval(0.03))
        }
        XCTAssertEqual(session.state, .idle)
        XCTAssertGreaterThanOrEqual(Date(), end.addingTimeInterval(-0.01))
        XCTAssertEqual(releases, [1, 2])
        XCTAssertEqual(expiries, 1)
    }
}
