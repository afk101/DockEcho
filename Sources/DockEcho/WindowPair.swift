import AppKit
import ApplicationServices

/// The preview and the focused window supply their own process handles. IDs are
/// corroboration only; never find a replacement by ID, name, position or order.
struct PairWindow {
    let owner: WindowSearchApp
    let target: MoveTarget
}

struct WindowPairAccess {
    var current = WindowPinAccess().current
    var windows = MoveWindowAccess()
    var focused: (pid_t) -> AXUIElement? = { pid in
        let app = AXUIElementCreateApplication(pid)
        guard AXUIElementSetMessagingTimeout(app, MoveUndoDefaults.elementTimeout) == .success,
              AX.bool(app, kAXFrontmostAttribute) == true else { return nil }
        return AX.element(app, kAXFocusedWindowAttribute)
    }
    var standard: (AXUIElement) -> Bool = {
        AXUIElementSetMessagingTimeout($0, MoveUndoDefaults.elementTimeout) == .success &&
            AX.string($0, kAXSubroleAttribute) == kAXStandardWindowSubrole && AX.bool($0, kAXModalAttribute) == false
    }
    var onDesktop: (MoveTarget) -> Bool = { target in
        // Ask only about this window. AX membership alone cannot prove on-screen status.
        guard let rows = CGWindowListCopyWindowInfo(.optionIncludingWindow, target.windowID) as? [[String: Any]],
              rows.count == 1, let row = rows.first else { return false }
        return visible(row, for: target)
    }

    static func visible(_ row: [String: Any], for target: MoveTarget) -> Bool {
        (row[kCGWindowNumber as String] as? NSNumber)?.uint32Value == target.windowID &&
            (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == target.pid &&
            (row[kCGWindowLayer as String] as? NSNumber)?.intValue == 0 &&
            (row[kCGWindowIsOnscreen as String] as? Bool) == true &&
            ((row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 0) > 0
    }

    /// Pairing always resizes. Recovery may also move an unchanged, fixed-size window.
    func read(_ window: PairWindow, requiresResize: Bool = true) -> CGRect? {
        let target = window.target
        guard target.pid > 0, target.pid != getpid(), target.pid == window.owner.pid,
              target.windowID != 0, current(window.owner), window.owner.process?.isHidden != true,
              standard(target.element), !requiresResize || windows.canResize(target.element), onDesktop(target)
        else { return nil }
        // Last: verify AX PID, exact membership, ID, role, minimized/full-screen
        // state, movability and frame after the other capability queries.
        return windows.read(target)
    }

    func hasFocus(_ window: PairWindow) -> Bool {
        guard let live = focused(window.owner.pid) else { return false }
        return CFEqual(live, window.target.element)
    }
}

struct WindowPair {
    enum Result { case placed, unavailable, rejected, restored, incomplete }

    let area: WindowPairArea
    let selected: PairWindow
    let current: PairWindow
    private let original: [CGRect]
    private let goal: [CGRect]

    init?(selected: PairWindow, current: PairWindow, side: PairSide, ratio: PairRatio = PreviewDefaults.defaultPairRatio,
          area: WindowPairArea, access: WindowPairAccess) {
        guard let destinations = area.split(selected: side, ratio: ratio),
              !CFEqual(selected.target.element, current.target.element),
              selected.target.windowID != current.target.windowID,
              let first = access.read(selected), let second = access.read(current), access.hasFocus(current),
              !first.isEmpty, !second.isEmpty,
              area.display.frame.contains(first), area.display.frame.contains(second) else { return nil }
        self.area = area
        self.selected = selected
        self.current = current
        original = [first, second]
        goal = [destinations.selected, destinations.current]
    }

    /// On WindowMover.queue. Never activate an app, restore a minimized window
    /// or issue a MoveUndo ticket. The menu's two AX references never change.
    func apply(using access: WindowPairAccess, allowed: () -> Bool) -> Result {
        let pair = [selected, current]
        var expected = original
        var attempted = false
        var touched = Set<Int>()

        func matches(_ index: Int) -> Bool { access.read(pair[index]) == expected[index] }

        func place(_ index: Int, at destination: CGRect, recovering: Bool) -> Bool {
            let element = pair[index].target.element
            for next in area.steps(from: expected[index], to: destination) {
                // Recheck the other window too, unless independently recovering
                // this one after its peer closed or refused a write.
                guard allowed(), recovering || matches(1 - index), matches(index),
                      access.hasFocus(current), allowed() else { return false }
                let before = expected[index]
                attempted = true
                let accepted = before.size == next.size
                    ? access.windows.position(element, next.origin)
                    : access.windows.size(element, next.size)
                guard allowed() else { touched.insert(index); return false }
                let actual = access.read(pair[index])
                if actual != before { touched.insert(index) }
                // An unexplained position or size could be a later user edit:
                // do not adopt it as ours, even when the setter returned success.
                guard actual == next else { return false }
                expected[index] = next
                guard accepted else { return false }
            }
            return true
        }

        if allowed(), place(0, at: goal[0], recovering: false), place(1, at: goal[1], recovering: false),
           allowed(), matches(0), matches(1), access.hasFocus(current), allowed() { return .placed }

        guard attempted else { return .unavailable }
        for index in pair.indices.reversed() where touched.contains(index) {
            _ = place(index, at: original[index], recovering: true)
        }
        // Read both final frames independently, even if the first refused a
        // resize. We can only claim (or attempt) recovery of our own changes.
        let restored = pair.indices.map { allowed() && access.read(pair[$0]) == original[$0] }
        guard !touched.isEmpty else { return .rejected }
        return touched.allSatisfy { restored[$0] } ? .restored : .incomplete
    }
}
