import AppKit
import Combine

/// One focus snapshot per preview, one proposal per menu, no retained layout.
final class WindowPairController {
    struct Command {
        let run: (WindowInfo) -> Void
    }

    /// The label and placement share one snapshot, even for a disabled menu item.
    struct Prepare {
        let side: PairSide
        let ratio: PairRatio
        let command: (WindowInfo) -> Command?
    }

    private let preferences: PreviewPreferences
    private let privacy: PreviewPrivacy
    private var observations = Set<AnyCancellable>()
    private var revision: UInt = 0
    private var notice: MoveUndoPanel?
    private(set) var busy = false

    var access = WindowPairAccess()
    var frontmost: () -> WindowSearchApp? = {
        NSWorkspace.shared.frontmostApplication.flatMap(WindowSearchApp.eligible)
    }
    var windowID: (AXUIElement) -> CGWindowID = AX.windowID
    var displays: () -> [MoveDisplay] = MoveDisplay.connected
    var reservations: () -> [DockReservation] = { [] }
    var idle: () -> Bool = { NSEvent.pressedMouseButtons == 0 }
    var present: (MoveUndoPanel) -> Void = { $0.orderFrontRegardless() }
    var onContextChange: (() -> Void)?

    init(preferences: PreviewPreferences, privacy: PreviewPrivacy) {
        self.preferences = preferences
        self.privacy = privacy
        privacy.invalidated.sink { [weak self] in self?.contextChanged() }.store(in: &observations)
        preferences.$enabled.combineLatest(preferences.$pairEnabled, preferences.$pairSide, preferences.$pairRatio)
            .dropFirst().sink { [weak self] _ in self?.invalidate() }.store(in: &observations)
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.willSleepNotification] {
            NSWorkspace.shared.notificationCenter.publisher(for: name)
                .sink { [weak self] _ in self?.contextChanged() }.store(in: &observations)
        }
    }

    /// One existing set of workspace and privacy observations for both preview layouts.
    private func contextChanged() {
        invalidate()
        onContextChange?()
    }

    private func invalidate() {
        revision &+= 1
        notice?.orderOut(nil)
        notice = nil
    }

    /// Called before ordering the nonactivating preview. Never substitute a main
    /// window, DockEcho panel or another process when the focused element is missing.
    func menu(for owner: WindowSearchApp?, on id: CGDirectDisplayID, key: String,
              dismiss: @escaping (WindowInfo) -> Bool) -> Prepare? {
        guard preferences.enabled, preferences.pairEnabled, !privacy.rules.blocksPreviews else { return nil }
        let saved = revision
        let side = preferences.pairSide
        let ratio = preferences.pairRatio
        guard !busy, let owner, let front = frontmost(), front.pid != getpid(),
              let area = area(on: id, key: key), permitted(owner, front, in: area),
              let focused = access.focused(front.pid) else { return Prepare(side: side, ratio: ratio) { _ in nil } }
        let target = MoveTarget(element: focused, pid: front.pid, windowID: windowID(focused))
        let current = PairWindow(owner: front, target: target)
        // Query resize/move capabilities only for the tile whose menu is opened.
        return Prepare(side: side, ratio: ratio) { [weak self] info in
            guard let self, !self.busy, self.revision == saved, !info.isMinimized,
                  info.pid == owner.pid, self.valid(owner, front, in: area) else { return nil }
            let target = MoveTarget(element: info.element, pid: info.pid, windowID: info.windowID)
            let selected = PairWindow(owner: owner, target: target)
            guard let pair = WindowPair(selected: selected, current: current, side: side, ratio: ratio,
                                        area: area, access: self.access) else { return nil }
            return Command { [weak self] tile in
                guard let self, !self.busy, self.revision == saved, tile.pid == target.pid,
                      tile.windowID == target.windowID, CFEqual(tile.element, target.element),
                      dismiss(tile) else { return }
                self.perform(pair)
            }
        }
    }

    private func area(on id: CGDirectDisplayID, key: String) -> WindowPairArea? {
        let screens = displays()
        guard let height = screens.first?.frame.height,
              let display = screens.first(where: { $0.id == id && $0.key == key }),
              display.current(in: screens) != nil else { return nil }
        return WindowPairArea(display: display, reservations: reservations(), primaryHeight: height)
    }

    private func permitted(_ owner: WindowSearchApp, _ front: WindowSearchApp, in area: WindowPairArea) -> Bool {
        let policy = privacy.policy()
        let key = area.display.key
        guard let height = policy.displays.first?.frame.height else { return false }
        let screen = ScreenGeometry.cocoa(fromQuartz: area.display.frame, primaryHeight: height)
        // Both original frames and all intermediate frames must fit entirely inside this display.
        return policy.allowsPanel(on: key, bundleID: owner.bundleID, frame: screen) &&
            policy.allowsPanel(on: key, bundleID: front.bundleID)
    }

    private func valid(_ owner: WindowSearchApp, _ front: WindowSearchApp, in area: WindowPairArea) -> Bool {
        guard preferences.enabled, preferences.pairEnabled, let live = frontmost(),
              live.pid == front.pid, live.process == front.process, live.bundleID == front.bundleID,
              self.area(on: area.display.id, key: area.display.key) == area else { return false }
        return permitted(owner, front, in: area)
    }

    private func perform(_ pair: WindowPair) {
        dispatchPrecondition(condition: .onQueue(.main))
        invalidate() // consume this preview's commands before the first AX write
        let saved = revision
        busy = true
        WindowMover.queue.async { [weak self, access] in
            let result = pair.apply(using: access) {
                DispatchQueue.main.sync {
                    guard let self, self.revision == saved, self.idle() else { return false }
                    return self.valid(pair.selected.owner, pair.current.owner, in: pair.area)
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.busy = false
                guard self.revision == saved else { return }
                self.report(result, for: pair)
            }
        }
    }

    private func report(_ result: WindowPair.Result, for pair: WindowPair) {
        let display = pair.area.display
        guard result != .placed, let area = area(on: display.id, key: display.key),
              permitted(pair.selected.owner, pair.current.owner, in: area),
              let panel = MoveUndoPanel(pairResult: result),
              let height = privacy.policy().displays.first?.frame.height,
              panel.place(in: ScreenGeometry.cocoa(fromQuartz: area.usable, primaryHeight: height), nearBottom: true),
              privacy.policy().allowsPanel(on: display.key, frame: panel.frame) else { return }
        notice = panel
        present(panel)
        DispatchQueue.main.asyncAfter(deadline: .now() + MoveUndoDefaults.feedbackTime) { [weak self, weak panel] in
            guard let self, self.notice === panel else { return }
            panel?.orderOut(nil)
            self.notice = nil
        }
    }
}
