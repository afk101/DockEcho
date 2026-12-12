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
    private var pendingShow: DispatchWorkItem?
    private var pendingCapture: Task<Void, Never>?
    private var pendingCloseCheck: DispatchWorkItem?
    private var tracker: Timer?
    private var outsideSince: Date?
    private var generation = 0
    private var clickMonitor: Any?

    init(defaults: UserDefaults = .standard, mouseLocation: @escaping () -> NSPoint = { NSEvent.mouseLocation }) {
        preferences = PreviewPreferences(defaults: defaults)
        self.mouseLocation = mouseLocation
        preferences.onEnabledChange = { [weak self] enabled in
            if enabled { self?.requestPermissionsIfNeeded() } else { self?.hideNow() }
        }
        panel.content.onSelect = { [weak self] info, option in self?.select(info, option: option) }
        panel.content.onClose = { [weak self] info in self?.close(info) }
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
    }

    func requestPermissionsIfNeeded() {
        if !Permissions.accessibility { Permissions.requestAccessibility() }
        if !Permissions.screenRecording { Permissions.requestScreenRecording() }
    }

    func hover(_ hover: DockHover) {
        pendingShow?.cancel()
        pendingShow = nil
        guard isEnabled else { return }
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
        guard preferences.shouldShow(windowCount: windows.count) else { hideNow(); return }

        cancelPendingWork()
        let current = generation
        target = newTarget
        let maxWidth = (newTarget.orientation == .bottom ? newTarget.screen.frame.width
                                                         : newTarget.screen.frame.width / 2) - 40
        let icon = app.icon ?? NSWorkspace.shared.icon(forFile: app.bundleURL?.path ?? "/")
        let size = panel.content.show(appName: app.localizedName ?? "", windows: windows,
                                      placeholder: icon, maxWidth: maxWidth)
        place(size)
        panel.orderFrontRegardless()
        startTracking()

        let ids = windows.filter { !$0.isMinimized }.map(\.windowID)
        pendingCapture = Thumbnailer.capture(ids, maxPoints: 220) { [weak self] id, image in
            guard let self, self.generation == current else { return }
            self.panel.content.setThumbnail(image, for: id)
        }
    }

    /// Next to the icon, on the side away from the screen edge, kept on the same display.
    private func place(_ size: NSSize) {
        guard let t = target else { return }
        let bounds = t.screen.frame.insetBy(dx: 8, dy: 8)
        let gap: CGFloat = 8
        var origin: NSPoint
        switch t.orientation {
        case .bottom: origin = NSPoint(x: t.anchor.midX - size.width / 2, y: t.anchor.maxY + gap)
        case .left:   origin = NSPoint(x: t.anchor.maxX + gap, y: t.anchor.midY - size.height / 2)
        case .right:  origin = NSPoint(x: t.anchor.minX - gap - size.width, y: t.anchor.midY - size.height / 2)
        }
        origin.x = min(max(origin.x, bounds.minX), bounds.maxX - size.width)
        origin.y = min(max(origin.y, bounds.minY), bounds.maxY - size.height)
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        panel.content.layoutTiles()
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
        let point = mouseLocation()
        if acceptSwitch(at: point, from: t) { return }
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

    // MARK: Actions

    /// The ordinary click uses the Dock display by default; Option inverts that choice.
    private func select(_ info: WindowInfo, option: Bool) {
        guard let screen = target?.screen else { return }
        hideNow()
        WindowActions.focus(info, onto: preferences.useOriginalDisplay(option: option) ? nil : screen)
    }

    private func close(_ info: WindowInfo) {
        guard let screen = target?.screen else { return }
        guard WindowActions.close(info) else { NSSound.beep(); return }
        let size = panel.content.remove(info)
        if panel.content.isEmpty { hideNow() } else { place(size) }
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
