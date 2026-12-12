import AppKit
import ApplicationServices

/// Snapshot on the main thread. Keep all stored coordinates in AX (Quartz) points.
struct MoveDisplay: Equatable {
    let id: CGDirectDisplayID
    let key: String
    let frame: CGRect
    let visible: CGRect

    static func connected() -> [Self] {
        NSScreen.screens.map {
            Self(id: ScreenGeometry.displayID($0), key: ScreenGeometry.displayKey($0),
                 frame: ScreenGeometry.quartz(fromCocoa: $0.frame),
                 visible: ScreenGeometry.quartz(fromCocoa: $0.visibleFrame))
        }
    }

    func containsCenter(of rect: CGRect) -> Bool {
        !rect.isEmpty && frame.contains(CGPoint(x: rect.midX, y: rect.midY))
    }

    func current(in displays: [Self]) -> Self? {
        // A reused display number, a duplicate UUID or a new coordinate origin isn't safe.
        let matches = displays.filter { $0.key == key || $0.id == id }
        guard matches.count == 1, let match = matches.first,
              match.id == id, match.key == key, match.frame == frame else { return nil }
        return match
    }
}

/// Never retain a WindowInfo (title), an app's whole window list or a screenshot.
struct MoveTarget {
    let element: AXUIElement
    let pid: pid_t
    let windowID: CGWindowID

    // Membership comes first: an identically named or positioned replacement is not this window.
    func isListed(in windows: [AXUIElement], currentID: @autoclosure () -> CGWindowID) -> Bool {
        windows.contains { CFEqual($0, element) } && (windowID == 0 || currentID() == windowID)
    }

    func liveFrame() -> CGRect? {
        var owner: pid_t = 0
        guard AXUIElementGetPid(element, &owner) == .success, owner == pid,
              AXUIElementSetMessagingTimeout(element, MoveUndoDefaults.elementTimeout) == .success,
              isListed(in: AX.windows(of: pid), currentID: AX.windowID(element)),
              AX.string(element, kAXRoleAttribute) == kAXWindowRole,
              AX.bool(element, kAXMinimizedAttribute) == false,
              AX.bool(element, "AXFullScreen") == false,
              AX.isSettable(element, kAXPositionAttribute) else { return nil }
        return AX.frame(element)
    }
}

struct WindowTransfer {
    let target: MoveTarget
    let before: CGRect
    let after: CGRect
    let from: MoveDisplay
    let to: MoveDisplay

    /// Only pass the frame read back after a successful position write, never the requested frame.
    init?(target: MoveTarget, before: CGRect, after: CGRect, destination: MoveDisplay, displays: [MoveDisplay]) {
        guard !before.isEmpty, before != after, destination.id != 0,
              destination.containsCenter(of: after), !destination.containsCenter(of: before),
              let source = displays.first(where: { $0.containsCenter(of: before) }),
              source.id != 0, source.id != destination.id, source.key != destination.key else { return nil }
        self.target = target
        self.before = before
        self.after = after
        from = source
        to = destination
    }

    func fits(_ displays: [MoveDisplay]) -> Bool {
        from.current(in: displays)?.visible.contains(before) == true && to.current(in: displays) != nil
    }
}

/// AX work only. The caller rechecks the ticket, deadline, privacy and geometry before each write.
struct MoveWindowAccess {
    enum Result { case invalid, rejected, restored }

    var read: (MoveTarget) -> CGRect? = { $0.liveFrame() }
    var canResize: (AXUIElement) -> Bool = { AX.isSettable($0, kAXSizeAttribute) }
    var position: (AXUIElement, CGPoint) -> Bool = { AX.set($0, position: $1) }
    var size: (AXUIElement, CGSize) -> Bool = { AX.set($0, size: $1) }

    func restore(_ move: WindowTransfer, allowed: () -> Bool) -> Result {
        let target = move.target, element = target.element
        let original = move.before
        // A fixed-size window that kept its size only needs a position write.
        guard read(target) == move.after else { return .invalid }
        if original.size != move.after.size {
            // Checking resize capability is a separate IPC. Do not overwrite intervening edits.
            guard canResize(element), read(target) == move.after else { return .invalid }
        }
        guard allowed() else { return .invalid }
        guard position(element, original.origin), var placed = read(target) else { return .rejected }
        if placed.size != original.size {
            guard canResize(element), read(target) == placed, allowed(), size(element, original.size),
                  let resized = read(target), resized.size == original.size else { return .rejected }
            placed = resized
        }
        // As in WindowActions.apply, a size constraint can shift the origin on the destination.
        if placed.origin != original.origin {
            guard allowed(), position(element, original.origin) else { return .rejected }
        }
        return read(target) == original ? .restored : .rejected
    }
}
