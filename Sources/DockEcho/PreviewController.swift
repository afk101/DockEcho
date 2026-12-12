import AppKit

/// An icon hovered in the real Dock or in one of its copies.
struct HoverTarget {
    let bundleID: String
    let anchor: NSRect              // screen area the panel sits next to
    let screen: NSScreen            // display of the Dock that was used
    let orientation: DockOrientation
    var hitArea: NSRect? = nil      // copies include the space between drawn icons

    func sameIcon(as other: HoverTarget?) -> Bool {
        guard let other else { return false }
        return other.bundleID == bundleID
            && ScreenGeometry.displayID(other.screen) == ScreenGeometry.displayID(screen)
    }
}

/// What the pointer is on, in the real Dock or one of its copies.
enum DockHover {
    case app(HoverTarget)   // a running app's icon
    case other              // another icon (not running, folder, Trash...): previews go away
    case away               // no icon: the pointer may be on its way to the previews
}

/// Shows the window thumbnails of the hovered app, above its Dock icon.
final class PreviewController {
    typealias Capture = ([CGWindowID], CGFloat, @escaping (CGWindowID, CGImage) -> Void) -> Task<Void, Never>?
    private let capture: Capture
    let preferences: PreviewPreferences

    var isEnabled: Bool {
        get { preferences.enabled }
        set { preferences.enabled = newValue }
    }

    private let panel = PreviewPanel()
    private let mouseLocation: () -> NSPoint
    private var switchCandidate: HoverTarget?
    private var motionSample = NSPoint.zero
    private var lastPoint = NSPoint.zero
    private var stationarySince: TimeInterval = 0
    private var target: HoverTarget?
    private var placement: PreviewPlacement?
    private var pendingShow: DispatchWorkItem?
    private var pendingCapture: Task<Void, Never>?
    private var pendingCloseCheck: DispatchWorkItem?
    private weak var zoomTarget: PreviewTileView?
    private var zoomDeadline: TimeInterval?
    private var zoomCapture: Task<Void, Never>?
    private var zoomPanel: PreviewZoomPanel?
    private var tracker: Timer?
    private var outsideSince: Date?
    private var generation = 0
    private var clickMonitor: Any?

    init(defaults: UserDefaults = .standard, capture: @escaping Capture = Thumbnailer.capture,
         mouseLocation: @escaping () -> NSPoint = { NSEvent.mouseLocation }) {
        self.capture = capture
        preferences = PreviewPreferences(defaults: defaults)
        self.mouseLocation = mouseLocation
        preferences.onEnabledChange = { [weak self] enabled in
            if enabled { self?.requestPermissionsIfNeeded() } else { self?.hideNow() }
        }
        panel.content.onSelect = { [weak self] info, option in self?.select(info, option: option) }
        panel.content.onCommand = { [weak self] info, command in self?.perform(command, for: info) }
        // A click anywhere else (on the real Dock too) dismisses the previews. Clicks in
        // DockEcho's own windows are not seen here; the copies report them separately.
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.hideNow()
        }
    }

    deinit {
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        tracker?.invalidate()
        pendingCapture?.cancel()
        zoomCapture?.cancel()
    }

    func requestPermissionsIfNeeded() {
        if !Permissions.accessibility { Permissions.requestAccessibility() }
        if !Permissions.screenRecording { Permissions.requestScreenRecording() }
    }

    func hover(_ hover: DockHover) {
        pendingShow?.cancel()
        pendingShow = nil
        guard isEnabled, !panel.content.isTrackingMenu else { return }
        let newTarget: HoverTarget
        switch hover {
        case .away:
            switchCandidate = nil
            return                          // the tracker decides when to hide
        case .other: hideNow(); return
        case .app(let t): newTarget = t
        }
        if panel.isVisible {
            if newTarget.sameIcon(as: target) {
                target = newTarget
                switchCandidate = nil
            } else {
                if !newTarget.sameIcon(as: switchCandidate) {
                    stationarySince = ProcessInfo.processInfo.systemUptime
                }
                switchCandidate = newTarget
            }
            return
        }
        let work = DispatchWorkItem { [weak self] in self?.show(newTarget) }
        pendingShow = work
        DispatchQueue.main.asyncAfter(deadline: .now() + preferences.delay, execute: work)
    }

    private func cancelPendingWork() {
        cancelZoom()
        pendingCapture?.cancel()
        pendingCapture = nil
        pendingCloseCheck?.cancel()
        pendingCloseCheck = nil
        pendingShow?.cancel()
        pendingShow = nil
        generation += 1                      // late thumbnails are ignored
    }

    func hideNow() {
        cancelPendingWork()
        tracker?.invalidate()
        tracker = nil
        outsideSince = nil
        target = nil
        placement = nil
        switchCandidate = nil
        panel.orderOut(nil)
        panel.content.clear()
    }

    // MARK: Showing

    private func show(_ newTarget: HoverTarget) {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: newTarget.bundleID)
        guard let app = apps.first(where: { $0.activationPolicy == .regular }) ?? apps.first else {
            hideNow()
            return
        }
        let windows = WindowList.windows(of: app)
        guard preferences.shouldShow(windowCount: windows.count),
              let placement = PreviewPlacement(visible: newTarget.screen.visibleFrame, anchor: newTarget.anchor,
                                               orientation: newTarget.orientation) else { hideNow(); return }

        cancelPendingWork()
        let current = generation
        target = newTarget
        self.placement = placement
        let groups = PreviewGroup.make(windows, local: ScreenGeometry.displayID(newTarget.screen),
                                       sort: preferences.sort)
        let icon = app.icon ?? NSWorkspace.shared.icon(forFile: app.bundleURL?.path ?? "/")
        let size = panel.content.show(appName: app.localizedName ?? "", groups: groups, placeholder: icon,
                                      available: placement.region.size, mode: preferences.mode, size: preferences.size)
        panel.setFrame(placement.frame(for: size), display: true)
        panel.orderFrontRegardless()
        startTracking()

        guard !panel.content.isList else { return }
        let ids = groups.flatMap(\.windows).filter { !$0.isMinimized }.map(\.windowID)
        pendingCapture = capture(ids, CGFloat(preferences.size.rawValue)) { [weak self] id, image in
            guard let self, self.generation == current else { return }
            self.panel.content.setThumbnail(image, for: id)
        }
    }

    // MARK: Hiding when the pointer leaves

    private func startTracking() {
        outsideSince = nil
        switchCandidate = nil
        motionSample = mouseLocation()
        lastPoint = motionSample
        guard tracker == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in self?.track() }
        RunLoop.main.add(timer, forMode: .common)
        tracker = timer
    }

    /// Keeps the panel while the pointer is on it, on the icon, or between the two.
    private func track() {
        guard panel.isVisible, let t = target else { hideNow(); return }
        // The menu can extend beyond the panel's original tracking region.
        if panel.content.isTrackingMenu {
            cancelZoom()
            outsideSince = nil
            switchCandidate = nil
            return
        }
        let point = mouseLocation()
        if acceptSwitch(at: point, from: t) { return }
        trackZoom(at: point)
        let zone = panel.frame.union(t.anchor).insetBy(dx: -6, dy: -6)
        if zone.contains(point) {
            outsideSince = nil
        } else if let since = outsideSince {
            if Date().timeIntervalSince(since) > 0.25 { hideNow() }
        } else {
            outsideSince = Date()
        }
    }

    /// Along the Dock, switch on movement. On the way to the open panel, switch only
    /// if the pointer actually settles on the neighbor instead of continuing into the panel.
    private func acceptSwitch(at point: NSPoint, from current: HoverTarget) -> Bool {
        let previous = motionSample
        let moved = hypot(point.x - previous.x, point.y - previous.y) >= PreviewSwitchConstants.motionSlop
        let now = ProcessInfo.processInfo.systemUptime
        if moved { motionSample = point }
        // Even sub-slop progress is motion, not a dwell; only its direction needs a baseline.
        if point != lastPoint { lastPoint = point; stationarySince = now }
        guard let next = switchCandidate else { return false }
        guard (next.hitArea ?? next.anchor).contains(point), !panel.frame.contains(point) else {
            switchCandidate = nil
            return false
        }
        if ScreenGeometry.displayID(next.screen) == ScreenGeometry.displayID(current.screen) {
            if moved {
                if Self.headsToward(panel.frame, from: previous, through: point) { return false }
            } else if now - stationarySince < PreviewSwitchConstants.settleInterval {
                return false
            }
        }
        show(next)
        return true
    }

    /// Does continued motion enter the panel? Intersect the forward ray's x and y
    /// intervals; the same test works for bottom, left and right Docks and clamped panels.
    static func headsToward(_ panel: NSRect, from previous: NSPoint, through point: NSPoint) -> Bool {
        var enter: CGFloat = 0, leave = CGFloat.infinity
        for (position, delta, low, high) in [(point.x, point.x - previous.x, panel.minX, panel.maxX),
                                             (point.y, point.y - previous.y, panel.minY, panel.maxY)] {
            if delta == 0 {
                if position < low || position > high { return false }
            } else {
                let a = (low - position) / delta, b = (high - position) / delta
                enter = max(enter, min(a, b))
                leave = min(leave, max(a, b))
            }
        }
        return enter <= leave
    }

    // MARK: Hover enlargement

    private func zoomTile(at point: NSPoint) -> PreviewTileView? {
        guard preferences.magnify, panel.isVisible, !panel.content.isTrackingMenu,
              let tile = panel.content.hitTest(panel.convertPoint(fromScreen: point)) as? PreviewTileView,
              !tile.info.isMinimized, tile.info.windowID != 0 else { return nil }
        return tile
    }

    /// Use the existing tracking timer for dwell, so invalidating it also cancels a pending zoom.
    private func trackZoom(at point: NSPoint) {
        guard let tile = zoomTile(at: point) else { cancelZoom(); return }
        let now = ProcessInfo.processInfo.systemUptime
        if tile !== zoomTarget {
            cancelZoom()
            zoomTarget = tile
            zoomDeadline = now + PreviewZoomConstants.delay
            return
        }
        guard let deadline = zoomDeadline, now >= deadline else { return }
        zoomDeadline = nil
        zoomCapture = capture([tile.info.windowID], PreviewZoomConstants.maxSide) {
            [weak self, weak tile] _, image in
            guard let self, let tile, self.zoomTarget === tile, self.zoomTile(at: self.mouseLocation()) === tile,
                  let region = self.placement?.region else { return }
            let zoom = PreviewZoomPanel()
            self.zoomPanel = zoom
            zoom.present(image, beside: tile, in: region, list: self.panel.content.isList)
        }
    }

    private func cancelZoom() {
        zoomTarget = nil
        zoomDeadline = nil
        zoomCapture?.cancel()
        zoomCapture = nil
        zoomPanel?.clear()
        zoomPanel = nil
    }

    // MARK: Actions

    /// The ordinary click uses the Dock display by default; Option inverts that choice.
    private func select(_ info: WindowInfo, option: Bool) {
        guard let screen = target?.screen else { return }
        hideNow()
        WindowActions.focus(info, onto: preferences.useOriginalDisplay(option: option) ? nil : screen)
    }

    private func perform(_ command: PreviewCommand, for info: WindowInfo) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard let screen = target?.screen else { return }
        switch command {
        case .close: close(info); return
        case .minimize: WindowActions.minimize(info)
        case .restore: WindowActions.focus(info)
        case .arrange(let layout): WindowActions.arrange(info, to: layout, on: screen)
        case .move(let id):
            guard let destination = ScreenGeometry.screen(withID: id) else { return }
            WindowActions.focus(info, onto: destination)
        case .minimizeAll:
            guard let app = NSRunningApplication(processIdentifier: info.pid) else { return }
            let windows = WindowList.windows(of: app)
            guard windows.contains(where: { $0.isSame(as: info) }) else { return }
            WindowActions.minimizeAll(windows)
        }
        hideNow()
    }

    private func close(_ info: WindowInfo) {
        guard let screen = target?.screen else { return }
        guard WindowActions.close(info) else { NSSound.beep(); return }
        cancelZoom()
        let size = panel.content.remove(info)
        if panel.content.isEmpty {
            hideNow()
        } else if let placement {
            panel.setFrame(placement.frame(for: size), display: true)
        }
        // The app may ask to save first: if the window is still there, bring it forward
        // (on the same display) so its dialog can be seen.
        pendingCloseCheck?.cancel()
        let check = DispatchWorkItem { [weak self] in
            guard let self, WindowList.contains(info) else { return }
            self.hideNow()
            WindowActions.focus(info, onto: screen)
        }
        pendingCloseCheck = check
        DispatchQueue.main.asyncAfter(deadline: .now() + PreviewSwitchConstants.closeCheckDelay, execute: check)
    }
}
