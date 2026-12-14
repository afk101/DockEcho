import AppKit

/// Both displays come from the panel's opening snapshot, in AX coordinates.
struct SearchWindowMove {
    enum Failure: Error { case unavailable, outside, cannotResize, unconfirmed }

    let source: MoveDisplay
    let destination: MoveDisplay

    init?(from origin: String, to target: String, displays: [MoveDisplay]) {
        func unique(_ key: String) -> MoveDisplay? {
            guard let screen = displays.first(where: { $0.key == key }), screen.id != 0,
                  !screen.visible.isEmpty, screen.frame.contains(screen.visible) else { return nil }
            return screen.current(in: displays)
        }
        guard let from = unique(origin), let to = unique(target), !from.frame.intersects(to.frame) else { return nil }
        source = from
        destination = to
    }

    /// Run on WindowMover.queue. Reuse the ordinary-window and exact AX membership checks
    /// from pairing, but allow a fixed-size window if it already fits.
    func apply(_ window: PairWindow, using access: WindowPairAccess,
               allowed: () -> Bool) -> Result<WindowTransfer, Failure> {
        guard allowed(), let before = access.read(window, requiresResize: false) else { return .failure(.unavailable) }
        // MoveUndo can only restore a frame that fits the original visible area.
        guard !before.isEmpty, source.visible.contains(before) else { return .failure(.outside) }
        var goal = WindowLayout.movedFrame(before, from: source.visible, to: destination.visible)
        goal.origin = CGPoint(x: goal.minX.rounded(), y: goal.minY.rounded())
        guard destination.visible.contains(goal) else { return .failure(.outside) }

        let target = window.target
        let shrink = before.size != goal.size
        let sized = CGRect(origin: before.origin, size: goal.size)
        func matches(_ frame: CGRect) -> Bool {
            allowed() && access.read(window, requiresResize: false) == frame && allowed()
        }
        func failed() -> Result<WindowTransfer, Failure> {
            // Undo only our exact intermediate resize, never a clamp or a later user edit.
            if shrink, access.windows.canResize(target.element), matches(sized) {
                _ = access.windows.size(target.element, before.size)
                _ = access.read(window, requiresResize: false)
            }
            return .failure(.unconfirmed)
        }

        if shrink && !access.windows.canResize(target.element) { return .failure(.cannotResize) }
        guard matches(before) else { return .failure(.unavailable) }
        if shrink {
            guard access.windows.size(target.element, sized.size), matches(sized) else { return failed() }
        }
        let accepted = access.windows.position(target.element, goal.origin)
        guard let actual = access.read(window, requiresResize: false), accepted, actual == goal,
              let move = WindowTransfer(target: target, before: before, after: actual,
                                        destination: destination, displays: [source, destination]) else { return failed() }
        return .success(move)
    }
}
