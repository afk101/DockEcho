import AppKit
import ApplicationServices

struct OffscreenWindow {
    enum Result { case moved, resized, unavailable, rejected }

    let window: PairWindow
    let original: CGRect
    let goal: CGRect
    let title: String
    var resizing: Bool { goal.size != original.size }

    /// Only on WindowMover.queue. Do not activate, restore, raise or issue an undo ticket.
    /// Shrink *before* moving: every write starts from a verified wholly offscreen frame.
    func recover(in area: OffscreenArea, using access: WindowPairAccess, allowed: () -> Bool) -> Result {
        let element = window.target.element
        func writable(_ frame: CGRect, resize: Bool) -> Bool {
            allowed() && area.location(of: frame) == .outside &&
                access.read(window, requiresResize: resize) == frame && allowed()
        }
        guard area.placement(for: original, keepSize: false) == goal,
              writable(original, resize: resizing) else { return .unavailable }
        let shrunk = CGRect(origin: original.origin, size: goal.size)
        func failed() -> Result {
            // Only undo our exact intermediate size, never an app clamp or a later user edit.
            if resizing && writable(shrunk, resize: true) {
                _ = access.windows.size(element, original.size)
                _ = access.read(window, requiresResize: false)
            }
            return .rejected
        }
        if resizing {
            guard access.windows.size(element, goal.size), writable(shrunk, resize: false) else { return failed() }
        }
        let accepted = access.windows.position(element, goal.origin)
        guard allowed(), let actual = access.read(window, requiresResize: false),
              accepted, actual == goal, area.destination.usable.contains(actual), allowed() else { return failed() }
        return resizing ? .resized : .moved
    }
}

/// The AX application's current members are the only candidates. Do not call
/// WindowList.windows (its preview fallback can match a different window by frame).
struct OffscreenCatalog {
    var access = WindowPairAccess()
    var members = AX.knownWindows
    var windowID = AX.windowID
    var title = WindowPinAccess().title
    var initialFrame: (AXUIElement) -> CGRect? = {
        guard AXUIElementSetMessagingTimeout($0, MoveUndoDefaults.elementTimeout) == .success,
              let size = WindowList.listedSize($0), let origin = AX.point($0) else { return nil }
        return CGRect(origin: origin, size: size)
    }

    func read(_ app: WindowSearchApp, in area: OffscreenArea, policy: PreviewPrivacyPolicy,
              keepSize: Bool, cancelled: () -> Bool) -> [OffscreenWindow]? {
        guard !cancelled(), area.permits(policy, app: app.bundleID), !app.bundleID.isEmpty,
              app.pid > 0, app.pid != getpid(), app.process?.isHidden != true, access.current(app) else { return [] }
        guard let list = members(app.pid) else { return nil }
        var results = [OffscreenWindow]()
        var seen = Set<CGWindowID>()
        for element in list {
            if cancelled() { return [] }
            guard let frame = initialFrame(element), let goal = area.placement(for: frame, keepSize: keepSize),
                  !cancelled() else { continue }
            let id = windowID(element)
            guard id != 0, seen.insert(id).inserted else { continue }
            let target = MoveTarget(element: element, pid: app.pid, windowID: id)
            let selected = PairWindow(owner: app, target: target)
            let resize = goal.size != frame.size
            guard access.read(selected, requiresResize: resize) == frame, !cancelled() else { continue }
            let name = title(element)
            guard !cancelled(), access.read(selected, requiresResize: resize) == frame else { continue }
            results.append(OffscreenWindow(window: selected, original: frame, goal: goal, title: name))
        }
        return results
    }
}
