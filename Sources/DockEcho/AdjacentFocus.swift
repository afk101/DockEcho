import AppKit

/// An immutable route, not a move plan. Use the whole display (not the Dock's
/// usable area) and verify the Quartz and privacy snapshots describe the same screens.
struct AdjacentFocusRoute {
    let source: PairWindow
    let original: NSRect
    let displays: [MoveDisplay]
    let destination: MoveDisplay
    let policy: PreviewPrivacyPolicy
    let height: CGFloat

    init?(source: PairWindow, frame: NSRect, direction: WindowMoveDirection,
          displays: [MoveDisplay], policy: PreviewPrivacyPolicy) {
        guard source.target.windowID != 0, !frame.isEmpty, displays.count > 1,
              displays.count == policy.displays.count,
              let height = displays.first(where: { $0.frame.origin == .zero })?.frame.height else { return nil }
        func cocoa(_ rect: CGRect) -> NSRect {
            ScreenGeometry.cocoa(fromQuartz: rect, primaryHeight: height)
        }
        for (index, display) in displays.enumerated() {
            guard display.id != 0, !display.key.isEmpty, !display.frame.isEmpty, display.current(in: displays) != nil,
                  !displays.prefix(index).contains(where: { $0.frame.intersects(display.frame) }),
                  policy.displays.contains(where: { $0.id == display.key && $0.frame == cocoa(display.frame) && !$0.mirrored })
            else { return nil }
        }
        guard let origin = displays.first(where: { cocoa($0.frame).contains(frame) }),
              policy.allowsPanel(on: origin.key, bundleID: source.owner.bundleID, frame: frame),
              let next = direction.neighbor(of: origin.frame, among: displays),
              policy.allowsPanel(on: next.key, frame: cocoa(next.frame)) else { return nil }
        self.source = source
        original = frame
        self.displays = displays
        self.destination = next
        self.policy = policy
        self.height = height
    }

    var visible: NSRect { ScreenGeometry.cocoa(fromQuartz: destination.visible, primaryHeight: height) }
}

struct AdjacentFocusMember: Equatable {
    let window: PairWindow
    let frame: NSRect

    static func == (lhs: Self, rhs: Self) -> Bool {
        let a = lhs.window, b = rhs.window
        return a.owner.process == b.owner.process && a.owner.bundleID == b.owner.bundleID &&
            a.target.pid == b.target.pid && a.target.windowID == b.target.windowID &&
            CFEqual(a.target.element, b.target.element) && lhs.frame == rhs.frame
    }
}

/// Read only on-screen window metadata and AX identities. A missing batch must
/// never promote the first response to a single-window shortcut.
struct AdjacentFocusCatalog {
    var access = SameScreenCycleAccess()
    var title = WindowSearchCatalog().title
    var application: (pid_t) -> WindowSearchApp? = {
        NSRunningApplication(processIdentifier: $0).flatMap(WindowSearchApp.eligible)
    }
    var desktop = {
        // The full-screen detector's row decoder only checks layer, visibility,
        // owner, number and bounds. No full-screen assumption or image request.
        (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]])?.compactMap(NativeFullScreenWindow.init)
    }

    func available(_ app: WindowSearchApp, policy: PreviewPrivacyPolicy) -> Bool {
        app.pid > 0 && app.pid != getpid() && !app.bundleID.isEmpty && !policy.rules.blocksPreviews &&
            !policy.rules.excludedApps.contains(app.bundleID) && app.process?.isHidden != true && access.pair.current(app)
    }

    func live(_ member: PairWindow, frame: NSRect, on route: AdjacentFocusRoute) -> Bool {
        let target = member.target
        guard !Task.isCancelled, available(member.owner, policy: route.policy),
              target.pid == member.owner.pid, let list = access.windows(target.pid),
              target.isListed(in: list, currentID: access.windowID(target.element)),
              access.pair.standard(target.element), access.normal(target.element),
              access.frame(target.element, target.pid, route.height) == frame else { return false }
        return access.pair.onDesktop(target)
    }

    func members(on route: AdjacentFocusRoute) async -> [AdjacentFocusMember]? {
        guard live(route.source, frame: route.original, on: route),
              access.pair.hasFocus(route.source), let desktop = desktop() else { return nil }
        let local = desktop.filter { route.destination.frame.contains($0.frame) }
        var members = [AdjacentFocusMember]()
        var numbers: Set<CGWindowID> = [route.source.target.windowID]
        for (pid, rows) in Dictionary(grouping: local, by: \.pid) {
            guard !Task.isCancelled else { return nil }
            guard let app = application(pid), app.pid == pid, available(app, policy: route.policy) else { continue }
            guard let list = access.windows(pid) else { return nil }
            for element in list {
                guard !Task.isCancelled else { return nil }
                let id = access.windowID(element)
                guard let row = rows.first(where: { $0.id == id }),
                      let frame = access.frame(element, pid, route.height),
                      frame == ScreenGeometry.cocoa(fromQuartz: row.frame, primaryHeight: route.height),
                      access.pair.standard(element), access.normal(element) else { continue }
                guard numbers.insert(id).inserted else { return nil }
                let target = MoveTarget(element: element, pid: pid, windowID: id)
                members.append(AdjacentFocusMember(window: PairWindow(owner: app, target: target), frame: frame))
            }
        }
        // AX order changes when a window becomes key. A stable order also keeps duplicate numbers fixed.
        return members.sorted { $0.window.target.windowID < $1.window.target.windowID }
    }

    /// No title is needed for a direct switch. Resolve labels only after all
    /// eligibility checks and verify the entire snapshot again before display.
    func results(_ members: [AdjacentFocusMember], on route: AdjacentFocusRoute) async -> [WindowSearchResult]? {
        guard members.count > 1 else { return nil }
        var results = [WindowSearchResult]()
        for member in members {
            let target = member.window.target
            guard live(member.window, frame: member.frame, on: route), !Task.isCancelled else { return nil }
            let info = WindowInfo(element: target.element, windowID: target.windowID, pid: target.pid,
                                  title: title(target.element), isMinimized: false)
            let location = WindowSearchLocation(frame: member.frame, source: route.destination.key,
                                                displays: route.policy.displays)
            results.append(WindowSearchResult(app: member.window.owner, window: info, source: route.destination.key,
                                              screenLabel: "本屏", location: location))
        }
        return await self.members(on: route) == members ? results : nil
    }
}
