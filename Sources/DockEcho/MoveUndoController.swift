import AppKit
import Combine

/// A ticket is issued at the click, *before* LaunchServices and any retries. No history stack.
final class MoveUndo {
    struct Request {
        fileprivate weak var owner: MoveUndo?
        fileprivate let number: UInt64
        let destination: MoveDisplay
        let displays: [MoveDisplay]

        func completed(_ target: MoveTarget, before: CGRect, after: CGRect, at time: TimeInterval) {
            dispatchPrecondition(condition: .onQueue(.main))
            guard let move = WindowTransfer(target: target, before: before, after: after,
                                            destination: destination, displays: displays) else { return }
            owner?.verify(move, number: number, completedAt: time)
        }
    }

    enum Notice: Equatable {
        case available(UInt64)
        case expired, invalidDisplay, invalidWindow, rejected, restored
    }

    private struct Record {
        let number: UInt64
        let move: WindowTransfer
        let deadline: TimeInterval
    }

    // The menu host owns the only instance. All state, NSScreen and privacy access is on main.
    static weak var current: MoveUndo?
    private let defaults: UserDefaults
    private let privacy: PreviewPrivacy
    private let displays: () -> [MoveDisplay]
    private let access: MoveWindowAccess
    private let now: () -> TimeInterval
    private let idle: () -> Bool
    private let bundleID: (pid_t) -> String?
    private let queue = WindowMover.queue
    private var observations = Set<AnyCancellable>()
    private var issued: UInt64 = 0
    private var latest: UInt64 = 0
    private var record: Record?
    private var timer: Timer?
    private(set) var notice: Notice?
    var changed: ((Notice?, String?) -> Void)?

    init(defaults: UserDefaults, privacy: PreviewPrivacy,
         displays: @escaping () -> [MoveDisplay] = MoveDisplay.connected,
         access: MoveWindowAccess = MoveWindowAccess(),
         bundleID: @escaping (pid_t) -> String? = { NSRunningApplication(processIdentifier: $0)?.bundleIdentifier },
         idle: @escaping () -> Bool = { NSEvent.pressedMouseButtons == 0 },
         now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.defaults = defaults
        self.privacy = privacy
        self.displays = displays
        self.access = access
        self.bundleID = bundleID
        self.idle = idle
        self.now = now
        privacy.invalidated.sink { [weak self] _ in self?.privacyOrScreensChanged() }.store(in: &observations)
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification, object: defaults)
            .sink { [weak self] _ in self?.settingsChanged() }.store(in: &observations)
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.willSleepNotification] {
            NSWorkspace.shared.notificationCenter.publisher(for: name)
                .sink { [weak self] _ in self?.reset() }.store(in: &observations)
        }
    }

    deinit { timer?.invalidate() }

    static func request(for screen: NSScreen?) -> Request? {
        guard let screen else { return nil }
        return current?.request(to: ScreenGeometry.displayID(screen))
    }

    func request(to id: CGDirectDisplayID) -> Request? {
        dispatchPrecondition(condition: .onQueue(.main))
        guard defaults.moveUndoEnabled else { return nil }
        let screens = displays()
        guard screens.count > 1, let destination = screens.first(where: { $0.id == id }) else { return nil }
        issued += 1
        return Request(owner: self, number: issued, destination: destination, displays: screens)
    }

    private func verify(_ move: WindowTransfer, number: UInt64, completedAt: TimeInterval) {
        guard number > latest else { return }
        // Never let an older success reappear, even after the newer one expires or is consumed.
        latest = number
        clear()
        let candidate = Record(number: number, move: move,
                               deadline: completedAt + TimeInterval(defaults.moveUndoDuration))
        guard invalidReason(candidate) == nil else { return }
        queue.async { [weak self, access] in
            guard access.read(move.target) == move.after else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.latest == number, self.invalidReason(candidate) == nil else { return }
                self.record = candidate
                self.show(.available(number), on: move.to.key, for: candidate.deadline - self.now())
            }
        }
    }

    func undo(_ number: UInt64) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard let entry = record, entry.number == number else { return }
        clear() // Consume before AX work; double clicks and stale menus cannot retarget.
        if let reason = invalidReason(entry) { return feedback(reason, entry) }
        queue.async { [weak self, access] in
            let result = access.restore(entry.move) {
                DispatchQueue.main.sync {
                    guard let self, self.latest == number, self.idle() else { return false }
                    return self.invalidReason(entry) == nil
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.latest == number else { return }
                switch result {
                case .invalid: self.feedback(self.invalidReason(entry) ?? .invalidWindow, entry)
                case .rejected: self.feedback(.rejected, entry)
                case .restored: self.feedback(.restored, entry)
                }
            }
        }
    }

    private func invalidReason(_ entry: Record) -> Notice? {
        if now() >= entry.deadline { return .expired }
        guard entry.move.fits(displays()) else { return .invalidDisplay }
        guard defaults.moveUndoEnabled, permitted(entry.move) else { return .invalidWindow }
        return nil
    }

    private func permitted(_ move: WindowTransfer) -> Bool {
        let policy = privacy.policy()
        let bundle = policy.rules.excludedApps.isEmpty ? nil : bundleID(move.target.pid)
        guard (bundle != nil || policy.rules.excludedApps.isEmpty),
              policy.allowsPanel(on: move.to.key, bundleID: bundle),
              policy.allowsPanel(on: move.from.key),
              let height = policy.displays.first?.frame.height else { return false }
        return policy.allowsSource(ScreenGeometry.cocoa(fromQuartz: move.before, primaryHeight: height)) &&
            policy.allowsSource(ScreenGeometry.cocoa(fromQuartz: move.after, primaryHeight: height))
    }

    func panelArea(for key: String) -> NSRect? {
        guard let display = displays().first(where: { $0.key == key }),
              let height = privacy.policy().displays.first?.frame.height else { return nil }
        return ScreenGeometry.cocoa(fromQuartz: display.visible, primaryHeight: height)
    }

    func settingsChanged() {
        if !defaults.moveUndoEnabled { reset() }
        else if let entry = record, let reason = invalidReason(entry) {
            clear()
            feedback(reason, entry)
        }
    }

    private func privacyOrScreensChanged() {
        let previous = record
        reset()
        if let previous, !previous.move.fits(displays()) { feedback(.invalidDisplay, previous) }
    }

    func reset() {
        issued += 1
        latest = issued
        clear()
    }

    private func clear() {
        timer?.invalidate()
        timer = nil
        record = nil
        notice = nil
        changed?(nil, nil)
    }

    private func feedback(_ notice: Notice, _ entry: Record) {
        let key = entry.move.to.key
        guard defaults.moveUndoEnabled, privacy.policy().allowsPanel(on: key) else { return }
        show(notice, on: key, for: MoveUndoDefaults.feedbackTime)
    }

    private func show(_ notice: Notice, on key: String, for interval: TimeInterval) {
        self.notice = notice
        let timer = Timer(timeInterval: interval, repeats: false) { [weak self] timer in
            guard let self, self.timer === timer else { return }
            let expired = self.record
            self.clear()
            if let expired { self.feedback(.expired, expired) }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
        changed?(notice, key)
    }
}
