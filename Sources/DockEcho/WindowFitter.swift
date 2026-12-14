import AppKit
import ApplicationServices

/// Space taken by a copy on its display, along the Dock's edge.
struct DockReservation: Equatable {
    let screenFrame: NSRect      // Cocoa coordinates
    let visibleFrame: NSRect     // what macOS considers usable (it ignores the copies)
    let orientation: DockOrientation
    let inset: CGFloat           // depth of the copy's shelf from the screen edge
}

/// All calls here can block on another process. The main thread only validates the request.
struct WindowFitAccess {
    var windows: (pid_t) -> [AXUIElement] = AX.windows
    var frame: (AXUIElement) -> CGRect? = { window in
        guard AX.string(window, kAXSubroleAttribute) == kAXStandardWindowSubrole,
              AX.bool(window, kAXMinimizedAttribute) != true,
              AX.bool(window, "AXFullScreen") != true else { return nil }
        return AX.frame(window)
    }
    var position: (AXUIElement, CGPoint) -> Bool = AX.set(_:position:)
    var size: (AXUIElement, CGSize) -> Bool = AX.set(_:size:)
}

/// macOS only keeps zoomed, filled and tiled windows clear of the real Dock: on the other
/// displays they end up under DockEcho's copy. This shortens the windows of the active app that
/// are snapped to the Dock's edge of a display with a copy so they stop at the shelf, like the
/// real Dock does.
final class WindowFitter {
    private static let enabledKey = GeneralPreference.keepWindowsClearOfDock.key

    static var isEnabled: Bool {
        get { GeneralPreference.keepWindowsClearOfDock.value(in: .standard) }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    /// Current reservations, one per display with a visible (not auto-hidden) copy.
    var reservations: (() -> [DockReservation])?

    /// AX reads can outlast the copy or its reservation. Consult the controller once more
    /// before a resize, not the old list from before a mode or native Dock change.
    func stillReserves(_ region: DockReservation) -> Bool {
        reservations?().contains(region) == true
    }

    private var timer: Timer?
    private let queue = DispatchQueue(label: "DockEcho.WindowFitter", qos: .userInitiated)
    private let defaults: UserDefaults
    private var activation: UInt = 0
    private(set) var busy = false
    var access = WindowFitAccess()
    var ready = { Permissions.accessibility && NSEvent.pressedMouseButtons == 0 }
    var frontmost: () -> WindowSearchApp? = {
        NSWorkspace.shared.frontmostApplication.flatMap(WindowSearchApp.eligible)
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func start() {
        let t = Timer(timeInterval: 0.4, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(appActivated),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
    }

    @objc private func appActivated() {
        activation &+= 1 // Even a switch away and back retires a pending read.
        tick()
    }

    private func eligibleApp() -> WindowSearchApp? {
        // Never fight a drag or a live resize. Recheck identity after the permission probe.
        guard GeneralPreference.keepWindowsClearOfDock.value(in: defaults), ready(),
              let app = frontmost(), app.bundleID != Bundle.main.bundleIdentifier,
              FitExceptions(defaults)?.contains(app.bundleID) == false else { return nil }
        return app
    }

    func tick() {
        guard !busy, let app = eligibleApp(), let list = reservations?(), !list.isEmpty,
              let height = NSScreen.screens.first?.frame.height else { return }
        let started = activation
        busy = true
        // Accessibility calls can block on a busy app: keep them off the main thread.
        queue.async { [weak self, access] in
            Self.fit(pid: app.pid, reservations: list, primaryHeight: height, access: access) { region in
                DispatchQueue.main.sync {
                    guard let self, self.activation == started, let live = self.eligibleApp(),
                          live.pid == app.pid, live.bundleID == app.bundleID, live.process == app.process,
                          NSScreen.screens.first?.frame.height == height else { return false }
                    // Before the first frame we don't know which display owns the window.
                    if let region { return self.stillReserves(region) }
                    return self.reservations?() == list
                }
            }
            DispatchQueue.main.async { [weak self] in self?.busy = false }
        }
    }

    private static func fit(pid: pid_t, reservations: [DockReservation], primaryHeight: CGFloat,
                            access: WindowFitAccess, current: (DockReservation?) -> Bool) {
        guard current(nil) else { return }
        for w in access.windows(pid) {
            guard current(nil) else { return }
            var owner: pid_t = 0
            guard AXUIElementGetPid(w, &owner) == .success, owner == pid, let q = access.frame(w) else { continue }
            // Cocoa frame (y up from the bottom of the primary display).
            let f = ScreenGeometry.cocoa(fromQuartz: q, primaryHeight: primaryHeight)
            guard let r = reservation(for: f, in: reservations) else { continue }
            let s = r.screenFrame
            let tolerance: CGFloat = 2
            let minLength: CGFloat = 120

            switch r.orientation {
            case .bottom:
                let limit = s.minY + r.inset
                guard abs(f.minY - r.visibleFrame.minY) <= tolerance, f.minY < limit - 1,
                      f.maxY - limit >= minLength, current(r) else { continue }
                // The top edge stays put: in Quartz coordinates only the height changes.
                _ = access.size(w, CGSize(width: f.width, height: f.maxY - limit))
            case .left:
                let limit = s.minX + r.inset
                guard abs(f.minX - r.visibleFrame.minX) <= tolerance, f.minX < limit - 1,
                      f.maxX - limit >= minLength, current(r) else { continue }
                // Moving the window is itself a blocking AX call. Never reuse its authorization.
                guard access.position(w, CGPoint(x: limit, y: q.minY)), current(r) else { continue }
                _ = access.size(w, CGSize(width: f.maxX - limit, height: f.height))
            case .right:
                let limit = s.maxX - r.inset
                guard abs(f.maxX - r.visibleFrame.maxX) <= tolerance, f.maxX > limit + 1,
                      limit - f.minX >= minLength, current(r) else { continue }
                _ = access.size(w, CGSize(width: limit - f.minX, height: f.height))
            }
        }
    }

    /// The reservation of the display showing most of the window.
    private static func reservation(for f: NSRect, in list: [DockReservation]) -> DockReservation? {
        func area(_ r: NSRect) -> CGFloat { r.isNull ? 0 : r.width * r.height }
        guard let best = list.max(by: { area($0.screenFrame.intersection(f)) < area($1.screenFrame.intersection(f)) }),
              area(best.screenFrame.intersection(f)) > area(f) / 2 else { return nil }
        return best
    }
}
