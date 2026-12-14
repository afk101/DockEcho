import AppKit

/// A candidate becomes the one return trip only after the final AX read matches.
struct WindowTile {
    enum Result { case placed, unavailable, rejected, incomplete }

    let window: PairWindow
    let screens: [MoveDisplay]
    let area: WindowPairArea
    let before: CGRect
    let after: CGRect

    func matches(_ info: WindowInfo) -> Bool {
        let target = window.target
        return target.pid == info.pid && target.windowID == info.windowID && CFEqual(target.element, info.element)
    }

    /// WindowMover.queue only. Never activate, deminimize, or adopt an app's clamped frame.
    func apply(restoring: Bool, using access: WindowPairAccess, allowed: () -> Bool) -> Result {
        let start = restoring ? after : before
        let goal = restoring ? before : after
        let path = [start] + area.steps(from: start, to: goal, within: area.available)
        let element = window.target.element

        func matches(_ frame: CGRect) -> Bool {
            allowed() && access.read(window) == frame && allowed()
        }
        func write(_ from: CGRect, _ to: CGRect) -> Bool {
            from.size == to.size
                ? access.windows.position(element, to.origin)
                : access.windows.size(element, to.size)
        }

        guard path.allSatisfy({ area.available.contains($0) }) else { return .unavailable }
        for index in path.indices.dropFirst() {
            let previous = path[index - 1], next = path[index]
            guard matches(previous) else { return index == 1 ? .unavailable : .incomplete }
            let accepted = write(previous, next)
            guard allowed(), let actual = access.read(window), allowed() else { return .incomplete }
            if accepted && actual == next { continue }

            // A refused setter can still change the frame. Reverse only our verified
            // intermediate steps, once each; never write over a different or final frame.
            guard actual == previous || (actual == next && next != goal) else { return .incomplete }
            let reached = actual == previous ? index - 1 : index
            for i in stride(from: reached, to: 0, by: -1) {
                guard matches(path[i]), write(path[i], path[i - 1]), matches(path[i - 1]) else { return .incomplete }
            }
            return .rejected
        }
        return matches(goal) ? .placed : .incomplete
    }
}

/// Owned by the preview controller. No MoveUndo ticket, defaults write, window title or polling.
final class TileUndoController {
    private let defaults: UserDefaults
    private let privacy: PreviewPrivacy
    private var record: WindowTile?
    private var revision: UInt = 0
    private var notice: MoveUndoPanel?
    private(set) var busy = false
    var access = WindowPairAccess()
    var displays = MoveDisplay.connected
    var reservations: () -> [DockReservation] = { [] }
    var independent: (MoveDisplay) -> Bool = {
        $0.key != String($0.id) && CGDisplayIsOnline($0.id) != 0 && CGDisplayIsActive($0.id) != 0 &&
            CGDisplayBounds($0.id) == $0.frame && CGDisplayIsInMirrorSet($0.id) == 0 &&
            CGDisplayIsInHWMirrorSet($0.id) == 0
    }
    var idle = { NSEvent.pressedMouseButtons == 0 }
    var now = { ProcessInfo.processInfo.systemUptime }
    var focus: (WindowInfo, @escaping () -> Bool) -> Void = { WindowActions.focus($0, allowed: $1) }
    var present: (MoveUndoPanel) -> Void = { $0.orderFrontRegardless() }

    init(defaults: UserDefaults, privacy: PreviewPrivacy) {
        self.defaults = defaults
        self.privacy = privacy
        // Keep the ordinary-window, timeout and desktop checks. The final AX read
        // corroborates the preview's ID independently, even if it was inferred by bounds.
        let standard = access.standard
        access.standard = { standard($0) && Self.permitsTiling($0) }
    }

    /// Some providers advertise an additional tiling flag. It can veto a write,
    /// never prove identity. Ordinary AppKit windows need not expose one.
    private static func permitsTiling(_ element: AXUIElement) -> Bool {
        var names: CFArray?
        guard AXUIElementCopyAttributeNames(element, &names) == .success,
              let attributes = names as? [String] else { return false }
        return PreviewDefaults.tileStateAttributes.allSatisfy { name in
            !attributes.contains(name) || AX.bool(element, name) == false
        }
    }

    func reset() {
        record = nil
        advance()
    }

    /// A confirmed minimize must not revive an older tile when its button restores the window.
    func minimized(_ info: WindowInfo) {
        if record?.matches(info) == true { reset() }
    }

    private func advance() {
        revision &+= 1
        busy = false
        notice?.orderOut(nil)
        notice = nil
    }

    private func area(on id: CGDirectDisplayID, key: String, app: String,
                      screens: [MoveDisplay]) -> WindowPairArea? {
        let policy = privacy.policy()
        guard policy.rules == PreviewPrivacyRules(defaults), let primary = screens.first,
              primary.frame.origin == .zero, let screen = screens.first(where: { $0.id == id && $0.key == key }),
              screen.current(in: screens) != nil, independent(screen),
              !screens.contains(where: { $0.id != id && $0.frame.intersects(screen.frame) }),
              policy.allowsPanel(on: key, bundleID: app,
                                frame: ScreenGeometry.cocoa(fromQuartz: screen.frame, primaryHeight: primary.frame.height)),
              let exceptions = FitExceptions(defaults) else { return nil }
        return WindowPairArea(display: screen, reservations: exceptions.contains(app) ? [] : reservations(),
                              primaryHeight: primary.frame.height)
    }

    private func valid(_ tile: WindowTile) -> Bool {
        let display = tile.area.display
        return displays() == tile.screens &&
            area(on: display.id, key: display.key, app: tile.window.owner.bundleID, screens: tile.screens) == tile.area
    }

    /// Called only on a right click or the ellipsis, never for every tile at hover time.
    func ticket(for info: WindowInfo, on id: CGDirectDisplayID, key: String) -> UInt? {
        guard !busy, let tile = record, tile.matches(info) else { return nil }
        let saved = revision
        guard !info.isMinimized, valid(tile), access.read(tile.window) == tile.after else {
            if revision == saved { reset() } // An observed edit retires this record permanently.
            return nil
        }
        guard revision == saved, tile.area.display.id == id, tile.area.display.key == key else { return nil }
        return saved
    }

    func arrange(_ info: WindowInfo, owner: WindowSearchApp?, on id: CGDirectDisplayID, key: String,
                 to layout: WindowLayout, fallback: () -> Void) {
        advance()
        let saved = revision
        let screens = displays()
        let target = MoveTarget(element: info.element, pid: info.pid, windowID: info.windowID)
        let member = owner.map { PairWindow(owner: $0, target: target) }
        // Preserve legacy placement and focus outside this feature, including other
        // displays and minimized windows. Never fall back after starting a transaction.
        guard !info.isMinimized, let window = member, window.owner.pid == info.pid, info.windowID != 0,
              let area = area(on: id, key: key, app: window.owner.bundleID, screens: screens),
              let before = access.read(window), !before.isEmpty, area.available.contains(before) else {
            guard revision == saved else { return }
            if record?.matches(info) == true { record = nil }
            fallback()
            return
        }
        guard revision == saved else { return }
        let tile = WindowTile(window: window, screens: screens, area: area, before: before,
                              after: layout.frame(in: area.usable))
        if record?.matches(info) == true, record?.after != before { record = nil }
        perform(tile, restoring: false)
    }

    func restore(_ ticket: UInt, for info: WindowInfo, on id: CGDirectDisplayID, key: String) {
        guard ticket == revision, !busy, let tile = record, tile.matches(info),
              tile.area.display.id == id, tile.area.display.key == key else { return }
        reset() // Consume before dispatch. A double press cannot address a later record.
        guard !info.isMinimized, valid(tile) else { return }
        perform(tile, restoring: true)
    }

    private func perform(_ tile: WindowTile, restoring: Bool) {
        dispatchPrecondition(condition: .onQueue(.main))
        let saved = revision
        let deadline = now() + PreviewDefaults.tileSelectionLifetime
        busy = true
        WindowMover.queue.async { [weak self, access] in
            let result = tile.apply(restoring: restoring, using: access) {
                DispatchQueue.main.sync {
                    guard let self, self.revision == saved, self.now() <= deadline, self.idle() else { return false }
                    return self.valid(tile)
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.revision == saved else { return }
                self.busy = false
                guard self.valid(tile) else { return }
                if restoring {
                    self.report(result, for: tile)
                } else if result == .placed, self.now() <= deadline, self.idle() {
                    self.placed(tile, revision: saved)
                }
            }
        }
    }

    /// Preserve focus (including the delayed raise) only for a forward menu action.
    private func placed(_ tile: WindowTile, revision saved: UInt) {
        if tile.before != tile.after { record = tile }
        let target = tile.window.target
        let info = WindowInfo(element: target.element, windowID: target.windowID, pid: target.pid,
                              title: "", isMinimized: false)
        focus(info) { [weak self] in
            guard let self, self.revision == saved, self.valid(tile) else { return false }
            return self.access.read(tile.window) == tile.after && self.revision == saved
        }
    }

    private func report(_ result: WindowTile.Result, for tile: WindowTile) {
        let panel = MoveUndoPanel(tileResult: result)
        let visible = ScreenGeometry.cocoa(fromQuartz: tile.area.usable, primaryHeight: tile.screens[0].frame.height)
        guard panel.place(in: visible, nearBottom: true) else { return }
        notice = panel
        present(panel)
        DispatchQueue.main.asyncAfter(deadline: .now() + MoveUndoDefaults.feedbackTime) { [weak self, weak panel] in
            guard let self, self.notice === panel else { return }
            panel?.orderOut(nil)
            self.notice = nil
        }
    }
}
