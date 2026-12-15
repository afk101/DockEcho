import AppKit
import Combine

/// One key press, not a history. AX identity is authoritative; a window number
/// only corroborates a member, proves visibility and supplies a stable sort key.
struct SameScreenCycle {
    let focused: PairWindow
    let originalFrame: NSRect
    let members: Set<AXUIElement>
    let screen: NSRect
    let primaryHeight: CGFloat
}

struct SameScreenCycleAccess {
    var pair = WindowPairAccess()
    var windows = AX.knownWindows
    var frame = WindowSearchCatalog.windowFrame
    var windowID = AX.windowID
    var normal = { (element: AXUIElement) in
        AX.bool(element, kAXMinimizedAttribute) == false && AX.bool(element, "AXFullScreen") == false
    }

    /// The shared frame reader checks PID, window role and size, not movability.
    /// An occluded window can still be on this desktop.
    private func visible(_ element: AXUIElement, in cycle: SameScreenCycle) -> MoveTarget? {
        let source = cycle.focused.target
        guard let rect = frame(element, source.pid, cycle.primaryHeight), !rect.isEmpty,
              cycle.screen.contains(rect), !CFEqual(element, source.element) || rect == cycle.originalFrame,
              pair.standard(element), normal(element) else { return nil }
        let member = MoveTarget(element: element, pid: source.pid, windowID: windowID(element))
        guard member.windowID != 0, pair.onDesktop(member) else { return nil }
        return member
    }

    func unchanged(_ cycle: SameScreenCycle, target: MoveTarget) -> Bool {
        let source = cycle.focused.target
        guard let list = windows(source.pid), list.count == cycle.members.count, Set(list) == cycle.members
        else { return false }
        return source.isListed(in: list, currentID: windowID(source.element)) &&
            target.isListed(in: list, currentID: windowID(target.element))
    }

    /// Enumerate off the main thread. Never reselect after a failed final check.
    func next(_ cycle: SameScreenCycle, current: @MainActor () -> Bool) async -> MoveTarget? {
        let source = cycle.focused.target
        guard await current(), visible(source.element, in: cycle)?.windowID == source.windowID else { return nil }
        var candidates = [MoveTarget]()
        var numbers: Set<CGWindowID> = [source.windowID]
        for element in cycle.members where !CFEqual(element, source.element) {
            guard await current() else { return nil }
            guard let target = visible(element, in: cycle) else { continue }
            guard numbers.insert(target.windowID).inserted else { return nil }
            candidates.append(target)
        }
        // Raising a member can reorder AXWindows. Start from the actual focus every time.
        candidates.sort { $0.windowID < $1.windowID }
        guard let target = candidates.first(where: { $0.windowID > source.windowID }) ?? candidates.first,
              await current(), visible(source.element, in: cycle)?.windowID == source.windowID,
              await current(), visible(target.element, in: cycle)?.windowID == target.windowID,
              await current(), unchanged(cycle, target: target) else { return nil }
        return target
    }
}

extension MoveDisplay {
    static func independent(_ display: MoveDisplay) -> Bool {
        display.key != String(display.id) && CGDisplayIsOnline(display.id) != 0 && CGDisplayIsActive(display.id) != 0 &&
            CGDisplayBounds(display.id) == display.frame && CGDisplayIsInMirrorSet(display.id) == 0 &&
            CGDisplayIsInHWMirrorSet(display.id) == 0
    }
}

@MainActor
final class SameScreenCycleController {
    private let defaults: UserDefaults
    private let privacy: PreviewPrivacy
    private var pending: Task<Void, Never>?
    private var observations = Set<AnyCancellable>()
    var busy: Bool { pending != nil }

    var access = SameScreenCycleAccess()
    var frontmost: () -> WindowSearchApp? = {
        NSWorkspace.shared.frontmostApplication.flatMap(WindowSearchApp.eligible)
    }
    var displays = MoveDisplay.connected
    var independent = MoveDisplay.independent
    var hasAccess = { Permissions.accessibilityReported }
    var idle = { NSEvent.pressedMouseButtons == 0 }
    var raise = WindowActions.raiseInPlace
    var now = { ProcessInfo.processInfo.systemUptime }

    init(defaults: UserDefaults, privacy: PreviewPrivacy) {
        self.defaults = defaults
        self.privacy = privacy
    }

    private func available(_ app: WindowSearchApp) -> Bool {
        let rules = privacy.rules
        return !rules.blocksPreviews && rules == PreviewPrivacyRules(defaults) &&
            app.pid > 0 && app.pid != getpid() && !app.bundleID.isEmpty &&
            !rules.excludedApps.contains(app.bundleID) && hasAccess() &&
            access.pair.current(app) && app.process?.isHidden != true && idle()
    }

    private func allowed(_ display: MoveDisplay, among screens: [MoveDisplay], app: WindowSearchApp,
                         bounds: NSRect) -> Bool {
        display.id != 0 && !display.key.isEmpty && display.current(in: screens) != nil && independent(display) &&
            !screens.contains { $0.id != display.id && $0.frame.intersects(display.frame) } &&
            privacy.policy().allowsPanel(on: display.key, bundleID: app.bundleID, frame: bounds)
    }

    func cycle(whileCurrent: @escaping () -> Bool) {
        guard !busy, whileCurrent(), let app = frontmost(), available(app) else { return }
        let deadline = now() + FocusedWindowMoveDefaults.selectionLifetime
        let screens = displays()
        guard let height = screens.first?.frame.height, let element = access.pair.focused(app.pid),
              let frame = access.frame(element, app.pid, height), !frame.isEmpty,
              let display = screens.first(where: {
                  ScreenGeometry.cocoa(fromQuartz: $0.frame, primaryHeight: height).contains(frame)
              }) else { return }
        let bounds = ScreenGeometry.cocoa(fromQuartz: display.frame, primaryHeight: height)
        guard allowed(display, among: screens, app: app, bounds: bounds) else { return }
        let source = MoveTarget(element: element, pid: app.pid, windowID: access.windowID(element))
        guard source.windowID != 0, let list = access.windows(app.pid), list.count > 1,
              source.isListed(in: list, currentID: access.windowID(element)) else { return }
        let cycle = SameScreenCycle(focused: PairWindow(owner: app, target: source), originalFrame: frame,
                                    members: Set(list), screen: bounds, primaryHeight: height)
        guard cycle.members.count == list.count else { return }

        let current: @MainActor () -> Bool = { [weak self] in
            guard let self, !Task.isCancelled, whileCurrent(), self.available(app),
                  let front = self.frontmost(), front.pid == app.pid, front.process == app.process,
                  front.bundleID == app.bundleID, self.displays() == screens else { return false }
            return self.allowed(display, among: screens, app: app, bounds: bounds)
        }
        pending = Task { [access] in
            defer { observations.removeAll(); pending = nil }
            let target = await access.next(cycle) { current() && self.now() <= deadline }
            guard let target, current(), access.pair.hasFocus(cycle.focused),
                  current(), now() <= deadline else { return }
            // A timed-out AX call might still take effect. Wait even if it reported failure.
            _ = raise(target.element)
            await confirm(cycle, target: target, current: current)
        }
        watchUntilSettled()
    }

    private func watchUntilSettled() {
        privacy.invalidated.sink { [weak self] in self?.pending?.cancel() }.store(in: &observations)
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification,
                     NSWorkspace.willSleepNotification] {
            NSWorkspace.shared.notificationCenter.publisher(for: name)
                .sink { [weak self] _ in self?.pending?.cancel() }.store(in: &observations)
        }
    }

    /// Only poll while AX still reports the source or has no answer. A third focus belongs to the user.
    /// Neither a timeout nor a lost target may cause a second raise.
    private func confirm(_ cycle: SameScreenCycle, target: MoveTarget, current: () -> Bool) async {
        let deadline = now() + MouseShortcutConstants.focusSettle
        while current(), now() <= deadline {
            if let live = access.pair.focused(target.pid) {
                if CFEqual(live, target.element) && access.windowID(live) == target.windowID { return }
                guard CFEqual(live, cycle.focused.target.element) else { return }
            }
            guard current(), access.unchanged(cycle, target: target) else { return }
            try? await Task.sleep(nanoseconds: ShortcutConstants.cycleReadbackInterval)
        }
    }
}
