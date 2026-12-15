import AppKit
import Combine

/// A shortcut owns a single flight, from key-down through confirmation or
/// cancellation. Never let an older read close a new panel or inherit its choice.
@MainActor
final class AdjacentFocusController {
    private let defaults: UserDefaults
    private let privacy: PreviewPrivacy
    private var observations = Set<AnyCancellable>()
    private var pending: Task<Void, Never>?
    private(set) var panel: WindowSearchPanel?
    var busy: Bool { pending != nil }

    var catalog = AdjacentFocusCatalog()
    var displays = MoveDisplay.connected
    var independent = MoveDisplay.independent
    var frontmost: () -> WindowSearchApp? = {
        NSWorkspace.shared.frontmostApplication.flatMap(WindowSearchApp.eligible)
    }
    // A nonactivating panel can own the keyboard while the previous app
    // still claims its own AXFocusedWindow. Require both at key-down and handoff.
    var systemFocus: (MoveTarget) -> Bool = { target in
        guard let app = AX.element(AXUIElementCreateSystemWide(), kAXFocusedApplicationAttribute),
              AXUIElementSetMessagingTimeout(app, MoveUndoDefaults.elementTimeout) == .success,
              let element = AX.element(app, kAXFocusedWindowAttribute) else { return false }
        return CFEqual(element, target.element) && AX.windowID(element) == target.windowID
    }
    var hasAccess = { Permissions.accessibilityReported }
    var idle = { NSEvent.pressedMouseButtons == 0 }
    var observe = WindowReturnWatch.observe
    var present: (WindowSearchPanel) -> Void = { $0.makeKeyAndOrderFront(nil) }
    var prepare = WindowActions.prepareInPlace
    var activate = WindowActions.activatePrepared

    init(defaults: UserDefaults, privacy: PreviewPrivacy) {
        self.defaults = defaults
        self.privacy = privacy
    }

    func dismiss() {
        pending?.cancel()
        pending = nil
        observations.removeAll()
        panel?.clear()
        panel = nil
    }

    private func watch() {
        privacy.invalidated.sink { [weak self] in self?.dismiss() }.store(in: &observations)
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.willSleepNotification,
                     NSWorkspace.didActivateApplicationNotification] {
            NSWorkspace.shared.notificationCenter.publisher(for: name)
                .sink { [weak self] _ in self?.dismiss() }.store(in: &observations)
        }
    }

    private func route(_ direction: WindowMoveDirection) -> AdjacentFocusRoute? {
        let screens = displays()
        let policy = privacy.policy()
        guard screens.count > 1, screens.allSatisfy(independent), idle(), hasAccess(),
              policy.rules == PreviewPrivacyRules(defaults),
              let app = frontmost(), catalog.available(app, policy: policy),
              let height = screens.first(where: { $0.frame.origin == .zero })?.frame.height,
              let element = catalog.access.pair.focused(app.pid),
              let frame = catalog.access.frame(element, app.pid, height) else { return nil }
        let target = MoveTarget(element: element, pid: app.pid, windowID: catalog.access.windowID(element))
        guard systemFocus(target) else { return nil }
        return AdjacentFocusRoute(source: PairWindow(owner: app, target: target), frame: frame,
                                  direction: direction, displays: screens, policy: policy)
    }

    private func valid(_ route: AdjacentFocusRoute) -> Bool {
        let current = privacy.policy()
        let owner = route.source.owner
        guard current.rules == route.policy.rules, current.rules == PreviewPrivacyRules(defaults),
              current.displays == route.policy.displays, displays() == route.displays,
              route.displays.allSatisfy(independent), hasAccess(), catalog.available(owner, policy: current),
              let front = frontmost(), front.pid == owner.pid, front.process == owner.process,
              front.bundleID == owner.bundleID else { return false }
        if let panel {
            return current.allowsPanel(on: route.destination.key, frame: panel.frame) && route.visible.contains(panel.frame)
        }
        return true
    }

    func focus(_ direction: WindowMoveDirection, whileCurrent: @escaping () -> Bool) {
        let deadline = ProcessInfo.processInfo.systemUptime + FocusedWindowMoveDefaults.selectionLifetime
        guard !busy, whileCurrent(), let route = route(direction) else { return }
        let current = { [weak self] in !Task.isCancelled && whileCurrent() && self?.valid(route) == true }
        watch()
        pending = Task {
            defer { if !Task.isCancelled { dismiss() } }
            guard current(), let members = await catalog.members(on: route), let first = members.first,
                  current(), ProcessInfo.processInfo.systemUptime <= deadline else { return }
            if members.count == 1 {
                await handoff(first, among: members, on: route, by: deadline, current: current)
                return
            }
            guard let results = await catalog.results(members, on: route), current(),
                  ProcessInfo.processInfo.systemUptime <= deadline,
                  let frame = WindowSearchPanel.placement(in: route.visible, rows: CGFloat(results.count)),
                  route.policy.allowsPanel(on: route.destination.key, frame: frame) else { return }
            if let token = observe([route.source] + members.map(\.window), { [weak self] in self?.dismiss() }) {
                observations.insert(token)
            }
            guard current(), systemFocus(route.source.target), current(),
                  ProcessInfo.processInfo.systemUptime <= deadline else { return }
            show(results, frame: frame, direction: direction, members: members, route: route, current: current)
            // Some AX providers do not send destruction notices. Never refresh
            // rows in place, including when just one member remains.
            while current(), panel != nil {
                try? await Task.sleep(nanoseconds: ShortcutConstants.focusValidationInterval)
                guard current(), await catalog.members(on: route) == members else { return }
            }
        }
    }

    private func show(_ results: [WindowSearchResult], frame: NSRect, direction: WindowMoveDirection,
                      members: [AdjacentFocusMember], route: AdjacentFocusRoute, current: @escaping () -> Bool) {
        let list = WindowSearchPanel(frame: frame, frontOnly: false, destination: route.destination.key,
                                     locationMode: defaults.windowSearchLocation,
                                     rankMatches: defaults.windowSearchRankMatches,
                                     highlightMatches: defaults.windowSearchHighlightMatches, focusDirection: direction)
        panel = list
        list.onDismiss = { [weak self] in self?.dismiss() }
        list.onChoose = { [weak self, weak list] result in
            guard let self, let list, self.panel === list else { return }
            guard current(), let member = members.first(where: {
                let target = $0.window.target
                return target.pid == result.window.pid && target.windowID == result.window.windowID &&
                    CFEqual(target.element, result.window.element)
            }) else { self.dismiss(); return }
            self.pending?.cancel()
            list.clear()
            self.panel = nil
            let limit = ProcessInfo.processInfo.systemUptime + FocusedWindowMoveDefaults.selectionLifetime
            self.pending = Task {
                defer { if !Task.isCancelled { self.dismiss() } }
                await self.handoff(member, among: members, on: route, by: limit, current: current)
            }
        }
        guard current() else { dismiss(); return }
        present(list)
        guard panel === list else { return }
        guard current(), list.makeFirstResponder(list.query) else { dismiss(); return }
        list.listAdjacent(results)
    }

    /// Return the keyboard to the original app before verifying the two AX
    /// identities. No restore, launch, movement or fallback to the app's last key window.
    private func handoff(_ member: AdjacentFocusMember, among members: [AdjacentFocusMember],
                         on route: AdjacentFocusRoute, by deadline: TimeInterval, current: () -> Bool) async {
        let target = member.window
        func ready() -> Bool {
            current() && idle() && catalog.live(target, frame: member.frame, on: route) &&
                catalog.access.pair.hasFocus(route.source) && systemFocus(route.source.target) &&
                current() && ProcessInfo.processInfo.systemUptime <= deadline
        }
        guard current(), await catalog.members(on: route) == members,
              ready(), prepare(target.target.element) else { return }
        if target.owner.pid != route.source.owner.pid {
            // Like in-place return, allow AppKit to settle the prepared member
            // before asking its existing process to take focus.
            try? await Task.sleep(nanoseconds: ShortcutConstants.cycleReadbackInterval)
            guard current(), catalog.live(route.source, frame: route.original, on: route),
                  ready(), activate(target) else { return }
        }
        let limit = ProcessInfo.processInfo.systemUptime + MouseShortcutConstants.focusSettle
        while !Task.isCancelled, ProcessInfo.processInfo.systemUptime < limit {
            if catalog.access.pair.hasFocus(target) && systemFocus(target.target) { break }
            guard current(), catalog.access.pair.hasFocus(route.source) else { break }
            try? await Task.sleep(nanoseconds: ShortcutConstants.cycleReadbackInterval)
        }
    }
}
