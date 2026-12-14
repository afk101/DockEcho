import Foundation
import IOKit.pwr_mgt

/// One user-initiated assertion, never a saved or automatically renewed session.
@MainActor
final class IdleSleepSession {
    enum State: Equatable {
        case idle, active(until: Date), startFailed, stopFailed
    }

    private(set) var state: State = .idle
    var didExpire: (() -> Void)?
    private var assertion: IOPMAssertionID?
    private var timer: Timer?
    private let secondsPerMinute: TimeInterval
    private let create: (TimeInterval) -> IOPMAssertionID?
    private let release: (IOPMAssertionID) -> Bool

    init(secondsPerMinute: TimeInterval = IdleSleepDefaults.secondsPerMinute,
         create: @escaping (TimeInterval) -> IOPMAssertionID? = IdleSleepSession.acquire,
         release: @escaping (IOPMAssertionID) -> Bool = IdleSleepSession.relinquish) {
        self.secondsPerMinute = secondsPerMinute
        self.create = create
        self.release = release
    }

    deinit {
        timer?.invalidate()
        if let assertion { _ = release(assertion) }
    }

    func start(minutes: Int) {
        guard assertion == nil else { return }
        let duration = TimeInterval(IdleSleepDefaults.validated(minutes)) * secondsPerMinute
        guard duration.isFinite, duration > 0, let id = create(duration), id != kIOPMNullAssertionID else {
            state = .startFailed
            return
        }
        assertion = id
        let end = Date().addingTimeInterval(duration)
        state = .active(until: end)
        let timer = Timer(fire: end, interval: 0, repeats: false) { [weak self] fired in
            MainActor.assumeIsolated {
                guard let self, self.timer === fired else { return }
                self.stop()
                self.didExpire?()
            }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func stop() {
        if let assertion, !release(assertion) {
            // Keep ownership for retry. Never stack a second assertion on a failed release.
            state = .stopFailed
            return
        }
        timer?.invalidate()
        timer = nil
        assertion = nil
        state = .idle
    }

    private nonisolated static func acquire(_ duration: TimeInterval) -> IOPMAssertionID? {
        var id = IOPMAssertionID(kIOPMNullAssertionID)
        // Power management releases the ID even if the app's main loop is suspended.
        let result = IOPMAssertionCreateWithDescription(
            kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
            IdleSleepDefaults.assertionName as CFString, nil, nil, nil,
            duration, kIOPMAssertionTimeoutActionRelease as CFString, &id)
        return result == kIOReturnSuccess ? id : nil
    }

    private nonisolated static func relinquish(_ id: IOPMAssertionID) -> Bool {
        // The system timeout may already have removed this ID before our timer ran.
        IOPMAssertionRelease(id) == kIOReturnSuccess || IOPMAssertionCopyProperties(id)?.takeRetainedValue() == nil
    }
}
