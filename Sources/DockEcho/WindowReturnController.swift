import AppKit
import Combine

/// Main queue only. A pending selection is not a usable pair. Keep two
/// title-free identities only after the frontmost owner's AX focus agrees.
final class WindowReturnController {
    private let defaults: UserDefaults
    private let privacy: PreviewPrivacy
    private var confirmed: (previous: PairWindow, current: PairWindow)?
    private var observation: AnyCancellable?
    private var pending: Task<Void, Never>?
    private var queued = false
    private var notice: MoveUndoPanel?
    var busy: Bool { pending != nil }
    // Replacing the registration also retires the old pair.
    var enabled = false { didSet { reset() } }

    var access = SameScreenCycleAccess()
    var hasAccess = { Permissions.accessibilityReported }
    var frontmost: () -> WindowSearchApp? = {
        NSWorkspace.shared.frontmostApplication.flatMap(WindowSearchApp.eligible)
    }
    var observe = WindowReturnController.observePair
    var prepare = WindowActions.prepareInPlace
    var activate = WindowActions.activatePrepared
    var present: (MoveUndoPanel) -> Void = { $0.orderFrontRegardless() }

    init(defaults: UserDefaults, privacy: PreviewPrivacy) {
        self.defaults = defaults
        self.privacy = privacy
    }

    func reset() {
        pending?.cancel()
        pending = nil
        queued = false
        confirmed = nil
        observation = nil
        notice?.orderOut(nil)
        notice = nil
    }

    private func available(_ app: WindowSearchApp) -> Bool {
        enabled && !privacy.rules.blocksPreviews && privacy.rules == PreviewPrivacyRules(defaults) &&
            !privacy.rules.excludedApps.contains(app.bundleID) && hasAccess() &&
            app.pid > 0 && app.pid != getpid() && access.pair.current(app) && app.process?.isHidden != true
    }

    private func live(_ window: PairWindow) -> Bool {
        let target = window.target
        let policy = privacy.policy()
        guard target.pid == window.owner.pid, target.windowID != 0, available(window.owner),
              let height = policy.displays.first?.frame.height,
              let list = access.windows(target.pid), target.isListed(in: list, currentID: access.windowID(target.element)),
              access.pair.standard(target.element), access.normal(target.element), access.pair.onDesktop(target),
              let frame = access.frame(target.element, target.pid, height), !frame.isEmpty else { return false }
        return policy.displays.contains { $0.frame.intersects(frame) } && policy.allowsSource(frame)
    }

    private func matches(_ window: PairWindow, app: WindowSearchApp, element: AXUIElement) -> Bool {
        app.pid == window.owner.pid && app.process == window.owner.process && app.bundleID == window.owner.bundleID &&
            CFEqual(window.target.element, element) && access.windowID(element) == window.target.windowID
    }

    private func hasFocus(_ window: PairWindow) -> Bool {
        guard let front = frontmost(), front.pid == window.owner.pid,
              let element = access.pair.focused(front.pid) else { return false }
        return matches(window, app: front, element: element)
    }

    /// False leaves an ordinary preview selection to its original handler.
    /// No focus, an unsupported provider or the same window cannot start a history.
    func select(_ selected: PairWindow) -> Bool {
        reset()
        guard enabled, let app = frontmost(), available(app), available(selected.owner),
              let element = access.pair.focused(app.pid), !CFEqual(element, selected.target.element) else { return false }
        let source = MoveTarget(element: element, pid: app.pid, windowID: access.windowID(element))
        let previous = PairWindow(owner: app, target: source)
        guard source.windowID != selected.target.windowID, live(previous), live(selected),
              let token = observe(previous, selected, { [weak self] in self?.reset() }) else { return false }
        observation = token
        begin(from: previous, to: selected, shortcut: false)
        return true
    }

    func press() {
        guard enabled else { return }
        // During a flight, two additional presses cancel each other. Never
        // dispatch another request until the first one's focus is confirmed.
        if busy { queued.toggle(); return }
        guard let confirmed else { return unavailable() }
        begin(from: confirmed.current, to: confirmed.previous, shortcut: true)
    }

    private func begin(from source: PairWindow, to target: PairWindow, shortcut: Bool) {
        confirmed = nil
        let deadline = ProcessInfo.processInfo.systemUptime + FocusedWindowMoveDefaults.selectionLifetime
        pending = Task { @MainActor [weak self] in
            guard let self, !Task.isCancelled else { return }
            let success = await self.switchFocus(from: source, to: target, by: deadline)
            // reset() cancels this exact task. A late read must never clear or
            // publish over a newer selection, even if it refers to the same B.
            guard !Task.isCancelled else { return }
            self.pending = nil
            guard success else {
                if shortcut || self.queued { self.unavailable() } else { self.reset() }
                return
            }
            self.confirmed = (source, target)
            if self.queued { self.queued = false; self.press() }
        }
    }

    @MainActor private func switchFocus(from source: PairWindow, to target: PairWindow, by limit: TimeInterval) async -> Bool {
        guard live(source), live(target), hasFocus(source), !Task.isCancelled,
              ProcessInfo.processInfo.systemUptime <= limit, prepare(target.target.element) else { return false }
        if source.owner.pid != target.owner.pid {
            // AppKit can still restore its old key window if activated in the same
            // turn as AXRaise, even when AX already reports the requested member.
            try? await Task.sleep(nanoseconds: ShortcutConstants.cycleReadbackInterval)
            guard !Task.isCancelled, live(source), live(target) else { return false }
            if !hasFocus(target) {
                guard hasFocus(source), !Task.isCancelled, ProcessInfo.processInfo.systemUptime <= limit,
                      activate(target) else { return false }
            }
        }
        let deadline = ProcessInfo.processInfo.systemUptime + MouseShortcutConstants.focusSettle
        while !Task.isCancelled && ProcessInfo.processInfo.systemUptime <= deadline {
            guard available(source.owner), available(target.owner), let front = frontmost(),
                  front.pid == source.owner.pid || front.pid == target.owner.pid else { return false }
            if let focus = access.pair.focused(front.pid) {
                if matches(target, app: front, element: focus) {
                    return live(source) && live(target) && hasFocus(target)
                }
                guard matches(source, app: front, element: focus) else { return false }
            }
            try? await Task.sleep(nanoseconds: ShortcutConstants.cycleReadbackInterval)
        }
        return false
    }

    private func unavailable() {
        reset()
        guard let screen = NSScreen.main, !privacy.rules.blocksPreviews else { return }
        let panel = MoveUndoPanel.noPreviousWindow()
        guard panel.place(in: screen.visibleFrame, nearBottom: true),
              privacy.policy().allowsPanel(on: ScreenGeometry.displayKey(screen), frame: panel.frame) else { return }
        notice = panel
        present(panel)
        DispatchQueue.main.asyncAfter(deadline: .now() + MoveUndoDefaults.feedbackTime) { [weak self, weak panel] in
            guard let self, self.notice === panel else { return }
            panel?.orderOut(nil)
            self.notice = nil
        }
    }
}
