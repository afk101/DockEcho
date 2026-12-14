import AppKit
import Combine

@MainActor
final class FocusedWindowMoveController {
    private let defaults: UserDefaults
    private let privacy: PreviewPrivacy
    private var observations = Set<AnyCancellable>()
    private var revision: UInt = 0
    private(set) var busy = false

    var access = WindowPairAccess()
    var frontmost: () -> WindowSearchApp? = {
        NSWorkspace.shared.frontmostApplication.flatMap(WindowSearchApp.eligible)
    }
    var windowID = AX.windowID
    var initialFrame: (AXUIElement) -> CGRect? = {
        guard AXUIElementSetMessagingTimeout($0, MoveUndoDefaults.elementTimeout) == .success else { return nil }
        return AX.frame($0)
    }
    var hasAccess = { Permissions.accessibilityReported }
    var idle = { NSEvent.pressedMouseButtons == 0 }
    var now = { ProcessInfo.processInfo.systemUptime }
    var displays = MoveDisplay.connected
    var reservations: () -> [DockReservation] = { [] }
    var independent: (MoveDisplay) -> Bool = {
        $0.key != String($0.id) && CGDisplayIsOnline($0.id) != 0 && CGDisplayIsActive($0.id) != 0 &&
            CGDisplayBounds($0.id) == $0.frame && CGDisplayIsInMirrorSet($0.id) == 0 &&
            CGDisplayIsInHWMirrorSet($0.id) == 0
    }

    init(defaults: UserDefaults, privacy: PreviewPrivacy) {
        self.defaults = defaults
        self.privacy = privacy
        privacy.invalidated.sink { [weak self] in self?.revision &+= 1 }.store(in: &observations)
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.willSleepNotification] {
            NSWorkspace.shared.notificationCenter.publisher(for: name)
                .sink { [weak self] _ in self?.revision &+= 1 }.store(in: &observations)
        }
    }

    private func available(_ app: WindowSearchApp, screens: [MoveDisplay]) -> Bool {
        let rules = privacy.rules
        return app.pid > 0 && app.pid != getpid() && !app.bundleID.isEmpty &&
            !rules.blocksPreviews && !rules.excludedApps.contains(app.bundleID) &&
            rules == PreviewPrivacyRules(defaults) && idle() && hasAccess() &&
            screens.count > 1 && screens.allSatisfy(independent)
    }

    private func permitted(_ plan: FocusedWindowMove, app: WindowSearchApp) -> Bool {
        let policy = privacy.policy()
        return [plan.source, plan.destination].allSatisfy { screen in
            let frame = ScreenGeometry.cocoa(fromQuartz: screen.frame, primaryHeight: plan.primaryHeight)
            return policy.allowsPanel(on: screen.key, bundleID: app.bundleID, frame: frame)
        }
    }

    /// 按键时固定进程、焦点对象与原帧。排队期间绝不重新选窗，也不激活应用。
    func move(pointer: CGDirectDisplayID?, direction: WindowMoveDirection? = nil, whileCurrent: @escaping () -> Bool) {
        guard !busy, whileCurrent(), let app = frontmost() else { return }
        let saved = revision
        let deadline = now() + FocusedWindowMoveDefaults.selectionLifetime
        let target = defaults.focusedWindowTarget
        let shrink = defaults.focusedWindowShrink
        let screens = displays()
        let shelves = reservations()
        guard available(app, screens: screens),
              direction != nil || target != .pointer || screens.contains(where: { $0.id == pointer }),
              let element = access.focused(app.pid), let before = initialFrame(element),
              let plan = FocusedWindowMove(before: before, displays: screens, reservations: shelves,
                                           target: target, pointer: pointer, shrink: shrink, direction: direction),
              permitted(plan, app: app) else { return }
        let member = MoveTarget(element: element, pid: app.pid, windowID: windowID(element))
        guard member.windowID != 0 else { return }
        let window = PairWindow(owner: app, target: member)
        let request = MoveUndo.current?.request(to: plan.destination.id)
        let valid: @MainActor () -> Bool = { [weak self] in
            guard let self, self.revision == saved, whileCurrent(), self.now() <= deadline,
                  direction != nil || self.defaults.focusedWindowTarget == target,
                  self.defaults.focusedWindowShrink == shrink,
                  let front = self.frontmost(), front.pid == app.pid, front.process == app.process,
                  front.bundleID == app.bundleID, self.displays() == screens, self.reservations() == shelves,
                  self.available(app, screens: screens) else { return false }
            return self.permitted(plan, app: app)
        }

        let finish: @MainActor (WindowTransfer?, TimeInterval) -> Void = { [weak self] move, finished in
            self?.busy = false
            guard let move, valid(), let request, request.displays == screens else { return }
            request.completed(move.target, before: move.before, after: move.after, at: finished)
        }
        busy = true
        WindowMover.queue.async { [access] in
            let move = plan.apply(window, using: access) { DispatchQueue.main.sync(execute: valid) }
            let finished = ProcessInfo.processInfo.systemUptime
            DispatchQueue.main.async { finish(move, finished) }
        }
    }
}
