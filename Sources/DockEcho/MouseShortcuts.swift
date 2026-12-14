import AppKit

struct MouseScrollFilter {
    private var consumed = false
    private var lastPreciseTick: TimeInterval?

    /// Trackpads give us a gesture boundary. Keep each discrete mouse-wheel notch independent.
    mutating func gesture(x: CGFloat, y: CGFloat, phase: NSEvent.Phase, momentum: NSEvent.Phase,
                          precise: Bool, timestamp: TimeInterval) -> MouseGesture? {
        guard momentum.isEmpty else { return nil }
        if phase.contains(.began) { consumed = false }
        if !phase.intersection([.mayBegin, .ended, .cancelled]).isEmpty {
            consumed = false
            return nil
        }
        guard abs(y) > abs(x) else { return nil }
        if !phase.isEmpty {
            guard !consumed, !phase.contains(.stationary) else { return nil }
            consumed = true
        } else if precise {
            // Some high-resolution wheels supply no phases. Coalesce a continuous burst.
            defer { lastPreciseTick = timestamp }
            if let lastPreciseTick, timestamp - lastPreciseTick < MouseShortcutConstants.scrollPause {
                return nil
            }
        }
        return y > 0 ? .scrollUp : .scrollDown
    }
}

@MainActor final class MouseShortcuts {
    var defaults = UserDefaults.standard
    var actions = MouseActions.shared

    private var scroll = MouseScrollFilter()
    private var pressed: (item: DockItem, gesture: MouseGesture, plain: Bool)?
    var isPressed: Bool { pressed != nil }
    private var pending: (url: URL, choose: Bool, work: DispatchWorkItem)?
    private static weak var waiting: MouseShortcuts?
    static var waitingForChoice: Bool { waiting?.pending?.choose == true }

    func cancel() {
        pending?.work.cancel()
        pending = nil
        pressed = nil
        if Self.waiting === self { Self.waiting = nil }
    }

    func interrupt() {
        Self.waiting?.cancel()
        pressed = nil
    }

    func begin(_ event: NSEvent, at item: DockItem?) {
        let second = event.clickCount == 2 && pending?.url == item?.url
        interrupt()
        guard let item else { return }
        if event.type == .otherMouseDown {
            guard item.kind == .app else { return }
            pressed = (item, .middleClick, false)
        } else if item.kind == .app, let modifier = modifierGesture(event.modifierFlags) {
            pressed = (item, modifier, false)
        } else if item.kind == .app, event.clickCount > 1,
                  MouseGesture.doubleClick.action(in: defaults) != .off {
            if second { pressed = (item, .doubleClick, false) }
        } else {
            pressed = (item, .click, unmodified(event))
        }
    }

    private func unmodified(_ event: NSEvent) -> Bool {
        event.modifierFlags.intersection([.command, .option, .shift, .control, .function]).isEmpty
    }

    private func modifierGesture(_ flags: NSEvent.ModifierFlags) -> MouseGesture? {
        if flags.contains(.command), MouseGesture.commandClick.action(in: defaults) != .off { return .commandClick }
        if flags.contains(.option), MouseGesture.optionClick.action(in: defaults) != .off { return .optionClick }
        return nil
    }

    func end(_ event: NSEvent, at item: DockItem?, on screen: NSScreen?, showPanel: (DockItem) -> Void,
             chooseWindow: @escaping (@escaping () -> Void) -> Bool = { _ in false }) {
        guard let press = pressed, (event.type == .otherMouseUp) == (press.gesture == .middleClick) else { return }
        pressed = nil
        guard let item, press.item.id == item.id, press.item.url == item.url, press.item.pin == item.pin else { return }
        if item.opensPanel { return showPanel(item) }
        guard item.kind == .app else { return actions.activate(item, screen) }
        guard press.gesture == .click else {
            return actions.perform(press.gesture.action(in: defaults), for: item, on: screen)
        }
        let plain = press.plain && unmodified(event)
        let single = actions.singleClick(for: item, in: defaults, plain: plain)
        let double = MouseGesture.doubleClick.action(in: defaults)
        let perform = { [weak self] in
            guard let self else { return }
            let original = { [actions = self.actions] in actions.perform(single.action, for: item, on: screen) }
            if single.choose, item.installationCurrent, chooseWindow(original) { return }
            original()
        }
        guard double != .off else { return perform() }

        // Cancel on the second down, not the second up: holding the button must not move the app.
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pending = nil
            Self.waiting = nil
            guard MouseGesture.doubleClick.action(in: self.defaults) == double,
                  self.actions.singleClick(for: item, in: self.defaults, plain: plain) == single else { return }
            perform()
        }
        pending = (item.url, single.choose, work)
        Self.waiting = self
        DispatchQueue.main.asyncAfter(deadline: .now() + NSEvent.doubleClickInterval, execute: work)
    }

    func scrollAction(_ event: NSEvent) -> MouseAction {
        let gesture = scroll.gesture(x: event.scrollingDeltaX, y: event.scrollingDeltaY,
                                     phase: event.phase, momentum: event.momentumPhase,
                                     precise: event.hasPreciseScrollingDeltas, timestamp: event.timestamp)
        return gesture?.action(in: defaults) ?? .off
    }
}
