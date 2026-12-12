import Combine
import CoreAudio
import Foundation

/// One uninterrupted, enabled panel session. Notifications only invalidate a read; they never select a row.
@MainActor
final class ToolAudioOutput: ObservableObject {
    enum Feedback {
        case idle, reading, switching, switched, alreadyCurrent, unavailable, denied, unconfirmed, unreadable, noListener
    }

    @Published private(set) var outputs: AudioOutputs?
    @Published private(set) var feedback = Feedback.idle
    @Published private(set) var session: UUID?
    private let hal: AudioOutputHAL
    private let route: AudioOutputRoute
    private var unobserve: (() -> Void)?
    private var reading: Task<Void, Never>?
    private var writing: Task<Void, Never>?
    private var timeout: Task<Void, Never>?
    private var pending: AudioOutput.ID?
    private var notified = false

    init(_ hal: AudioOutputHAL) {
        self.hal = hal
        route = AudioOutputRoute(hal)
    }

    deinit {
        reading?.cancel()
        writing?.cancel()
        timeout?.cancel()
        unobserve?()
    }

    func start() {
        guard session == nil else { return }
        let key = UUID()
        session = key
        reload(key)
    }

    func stop() {
        guard session != nil else { return }
        session = nil
        reading?.cancel()
        writing?.cancel()
        reading = nil
        writing = nil
        finish(.idle)
        outputs = nil
        unobserve?()
        unobserve = nil
    }

    func reload(_ key: UUID) {
        guard session == key, pending == nil else { return }
        if unobserve == nil {
            unobserve = hal.observe { [weak self] selector in
                guard let self, self.session == key else { return }
                if self.pending != nil, selector == kAudioHardwarePropertyDefaultOutputDevice {
                    self.notified = true
                }
                self.read()
            }
        }
        guard unobserve != nil else { feedback = .noListener; return }
        feedback = .reading
        read()
    }

    func choose(_ id: AudioOutput.ID, in key: UUID) {
        guard session == key, pending == nil, let outputs, outputs.current != id,
              outputs.devices.contains(where: { $0.id == id }) else { return }
        reading?.cancel()
        pending = id
        notified = false
        feedback = .switching
        writing = Task { [weak self, route] in
            let result: Feedback
            do {
                result = try await route.submit(id) ? .switching : .alreadyCurrent
            } catch AudioOutputError.unavailable {
                result = .unavailable
            } catch AudioOutputError.denied {
                result = .denied
            } catch {
                result = .unconfirmed
            }
            guard !Task.isCancelled, let self else { return }
            self.writing = nil
            if result == .switching { self.scheduleFinalRead() }
            else { self.finish(result) }
            self.read()
        }
    }

    /// HAL may acknowledge a write before applying it. A timeout reads once more, never resubmits.
    private func scheduleFinalRead() {
        timeout = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: AudioOutputConstants.confirmationNanoseconds) }
            catch { return }
            self?.timeout = nil
            self?.read()
        }
    }

    private func read() {
        guard writing == nil else { return } // submit always reads again, including on refusal
        reading?.cancel()
        reading = Task { [weak self, route] in
            let snapshot = try? await route.read()
            guard !Task.isCancelled else { return }
            self?.received(snapshot)
        }
    }

    private func received(_ latest: AudioOutputs?) {
        let previous = outputs?.current
        outputs = latest
        guard let latest else { finish(.unreadable); return }
        guard let pending else {
            if feedback == .reading || feedback == .unreadable ||
                (previous != latest.current && (feedback == .switched || feedback == .alreadyCurrent)) {
                feedback = .idle
            }
            return
        }
        if !latest.devices.contains(where: { $0.id == pending }) { finish(.unavailable) }
        else if notified && latest.current == pending { finish(.switched) }
        else if timeout == nil { finish(.unconfirmed) }
    }

    private func finish(_ result: Feedback) {
        timeout?.cancel()
        timeout = nil
        pending = nil
        feedback = result
    }
}
