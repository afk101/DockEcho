import AppKit
import Combine

/// Bind both destinations to the same system drag. Never keep NSDraggingInfo or the payload.
struct FileDragID: Equatable {
    let sequence: Int
    let board: NSPasteboard.Name
    let revision: Int

    @MainActor init(_ sender: NSDraggingInfo) {
        sequence = sender.draggingSequenceNumber
        board = sender.draggingPasteboard.name
        revision = sender.draggingPasteboard.changeCount
    }
}

/// Shared by all copies. Only a live destination callback may show a list or request a raise.
/// The timer can only dismiss; background AX reads cannot commit an action.
@MainActor
final class DragWindowController {
    private typealias C = DragWindowDefaults
    @MainActor private final class Visit {
        weak var source: DockWindow?
        let index: Int
        let drag: FileDragID
        let context: WindowSearchContext
        let placement: PreviewPlacement
        let delay: TimeInterval
        var point: NSPoint
        var readyAt: TimeInterval
        var expires: TimeInterval
        var crossing = false
        var enteredList = false
        var app: WindowSearchApp?
        var reading = false
        var rows = [DragWindowRow]()
        var checked: TimeInterval = 0

        init(source: DockWindow, index: Int, drag: FileDragID, context: WindowSearchContext,
             placement: PreviewPlacement, point: NSPoint, now: TimeInterval, delay: TimeInterval) {
            self.source = source
            self.index = index
            self.drag = drag
            self.context = context
            self.placement = placement
            self.delay = delay
            self.point = point
            readyAt = now + delay
            expires = now + C.silence
        }

        func settled(at location: NSPoint, now: TimeInterval, changed: Bool = false) -> Bool {
            if changed || hypot(point.x - location.x, point.y - location.y) > C.slop {
                point = location
                readyAt = now + delay
            }
            return now >= readyAt
        }
    }

    private let defaults: UserDefaults
    private let privacy: PreviewPrivacy
    private let reads = OperationQueue()
    private var subscriptions = Set<AnyCancellable>()
    private var watchdog: AnyCancellable?
    private var visit: Visit?
    private var blocked: Int?
    private(set) var panel: DockPopoverPanel?
    var active: Bool { visit != nil }
    var onBegin: (() -> Void)?
    var catalog = DragWindowCatalog()
    var owner = DragWindowCatalog.owner
    var authorized = { AXIsProcessTrusted() }
    var now = { ProcessInfo.processInfo.systemUptime }
    var held = { NSEvent.pressedMouseButtons & 1 != 0 }
    var pointer = { NSEvent.mouseLocation }
    var present: (DockPopoverPanel) -> Void = { $0.orderFrontRegardless() }
    var focus: (WindowInfo) -> Void = WindowActions.focusDuringDrag

    init(defaults: UserDefaults, privacy: PreviewPrivacy) {
        self.defaults = defaults
        self.privacy = privacy
        reads.qualityOfService = .userInitiated
        reads.maxConcurrentOperationCount = 1
        privacy.invalidated.sink { [weak self] in self?.cancel() }.store(in: &subscriptions)
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification, object: defaults)
            .sink { [weak self] _ in
                guard let self, let visit = self.visit else { return }
                if !defaults.dragWindowsEnabled || defaults.dragWindowDelay != visit.delay { self.cancel() }
            }.store(in: &subscriptions)
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            workspace.publisher(for: name).sink { [weak self] _ in self?.cancel() }.store(in: &subscriptions)
        }
    }

    func owns(_ source: DockWindow) -> Bool { visit?.source === source }

    func removed(_ source: DockWindow) {
        if owns(source) { cancel() }
    }

    func ended(_ sender: NSDraggingInfo) {
        if sender.draggingSequenceNumber == visit?.drag.sequence { cancel() }
    }

    private func cancel(block: Bool = true) {
        guard let visit else { return }
        if block { blocked = visit.drag.sequence }
        self.visit = nil
        watchdog = nil
        reads.cancelAllOperations()
        (panel?.contentView as? DragWindowList)?.clear()
        panel?.orderOut(nil)
        panel = nil
    }

    /// On the short trip across the gap there is no armed row, only a display grace period.
    func exited(_ sender: NSDraggingInfo?, from source: DockWindow) {
        guard let visit, owns(source), !visit.enteredList else { return }
        guard let sender, FileDragID(sender) == visit.drag, held() else { return cancel() }
        guard panel != nil else { return cancel(block: false) }
        if !visit.crossing {
            visit.crossing = true
            visit.expires = now() + C.handoff
        }
    }

    func update(_ sender: NSDraggingInfo, from source: DockWindow, index: Int, anchor: NSRect,
                orientation: DockOrientation) {
        let sequence = sender.draggingSequenceNumber
        guard defaults.dragWindowsEnabled, blocked != sequence else { return }
        // Do not inspect a pasteboard or resume the same drag after a presentation.
        guard !privacy.presentationProtected else { blocked = sequence; return }
        if let visit, !owns(source) || visit.drag.sequence != sequence || visit.index != index || visit.enteredList {
            cancel(block: false)
        }
        let time = now()
        guard sender.draggingDestinationWindow === source, source.items.indices.contains(index),
              !sender.draggingSourceOperationMask.isEmpty, held(), authorized() else {
            cancel()
            blocked = sequence
            return
        }
        if visit == nil {
            begin(sender, source, index, anchor, orientation, time)
            return
        }
        guard let visit, accepts(sender, visit, time) else { return cancel() }
        visit.crossing = false
        if panel != nil { return refresh(visit, time) }
        guard visit.settled(at: sender.draggingLocation, now: time) else { return }
        if visit.app == nil {
            guard let app = owner(source.items[index]), app.bundleID == source.items[index].id,
                  catalog.available(app, in: visit.context) else { return cancel() }
            visit.app = app
            read(visit, app, time)
        } else if !visit.rows.isEmpty {
            show(visit)
        }
    }

    private func begin(_ sender: NSDraggingInfo, _ source: DockWindow, _ index: Int, _ anchor: NSRect,
                       _ orientation: DockOrientation, _ time: TimeInterval) {
        let id = FileDragID(sender)
        let item = source.items[index]
        guard item.kind == .app, item.isRunning,
              let screen = ScreenGeometry.screen(withID: source.displayID),
              let placement = PreviewPlacement(visible: screen.visibleFrame, anchor: anchor, orientation: orientation),
              sender.draggingPasteboard.pasteboardItems?.allSatisfy({ $0.types.contains(.fileURL) }) == true,
              let urls = FileDrop.urls(from: sender.draggingPasteboard), urls.allSatisfy(FolderLocalIO.isLocal)
        else { return }
        let policy = privacy.policy()
        let key = ScreenGeometry.displayKey(screen)
        guard Set(policy.displays.map(\.id)).count == policy.displays.count,
              policy.allowsPanel(on: key, bundleID: item.id, frame: anchor) else { blocked = id.sequence; return }
        let context = WindowSearchContext(policy: policy, destination: key, panel: anchor)
        visit = Visit(source: source, index: index, drag: id, context: context, placement: placement,
                      point: sender.draggingLocation, now: time, delay: defaults.dragWindowDelay)
        onBegin?()
        watchdog = Timer.publish(every: PreviewSwitchConstants.sourceCheckInterval, on: .main, in: .common)
            .autoconnect().sink { [weak self] _ in
                guard let self, let visit = self.visit else { return }
                if self.now() > visit.expires || visit.source == nil { self.cancel() }
            }
    }

    private func accepts(_ sender: NSDraggingInfo, _ visit: Visit, _ time: TimeInterval) -> Bool {
        guard FileDragID(sender) == visit.drag, !sender.draggingSourceOperationMask.isEmpty,
              time <= visit.expires, let source = visit.source,
              source.items.indices.contains(visit.index), defaults.dragWindowsEnabled,
              defaults.dragWindowDelay == visit.delay, held(), authorized() else { return false }
        let policy = privacy.policy()
        guard policy.rules == visit.context.policy.rules, policy.displays == visit.context.policy.displays,
              policy.allowsPanel(on: visit.context.destination, bundleID: source.items[visit.index].id, frame: panel?.frame)
        else { return false }
        if let app = visit.app, !catalog.available(app, in: visit.context) { return false }
        visit.expires = time + C.silence
        return true
    }

    /// A fresh check must *start* after the user settles on a row. Even a successful
    /// result only arms the next matching draggingUpdated, never a timer or a completion.
    private func refresh(_ visit: Visit, _ time: TimeInterval, selecting: Bool = false) {
        guard let app = visit.app, !visit.reading else { return }
        if (selecting && visit.checked < visit.readyAt) || time - visit.checked >= PreviewSwitchConstants.sourceCheckInterval {
            read(visit, app, time)
        }
    }

    private func read(_ visit: Visit, _ app: WindowSearchApp, _ time: TimeInterval) {
        visit.reading = true
        let rows = visit.rows, context = visit.context
        let operation = BlockOperation()
        operation.addExecutionBlock { [weak self, weak operation, weak visit, catalog] in
            guard let operation else { return }
            let cancelled = { operation.isCancelled }
            let result = rows.isEmpty ? catalog.read(app, in: context, cancelled: cancelled) :
                (catalog.valid(rows, for: app, in: context, cancelled: cancelled) ? rows : [])
            if cancelled() { return }
            DispatchQueue.main.async { [weak self, weak visit] in
                guard let self, let visit, visit === self.visit else { return }
                guard !result.isEmpty else { return self.cancel() }
                visit.reading = false
                visit.checked = time
                visit.rows = result
            }
        }
        reads.addOperation(operation)
    }

    private func show(_ visit: Visit) {
        let context = visit.context
        guard let app = visit.app, let display = context.policy.displays.first(where: { $0.id == context.destination }),
              let list = DragWindowList(app: app.name, display: display.frame, rows: visit.rows,
                                        available: visit.placement.region.size) else { return cancel() }
        let frame = visit.placement.frame(for: list.frame.size)
        let panel = DockPopoverPanel(content: list)
        panel.animationBehavior = .none
        panel.setFrame(frame, display: false)
        guard privacy.policy().allowsPanel(on: context.destination, bundleID: app.bundleID, frame: panel.frame)
        else { return cancel() }
        self.panel = panel
        list.onUpdate = { [weak self, weak list] sender, hit in
            guard let self, let list, list === self.panel?.contentView else { return }
            self.select(sender, in: list, hit: hit)
        }
        list.onCancel = { [weak self] _ in self?.cancel() }
        present(panel)
    }

    private func select(_ sender: NSDraggingInfo, in list: DragWindowList, hit: DragWindowList.Hit?) {
        let time = now()
        guard let visit, let panel, sender.draggingDestinationWindow === panel, accepts(sender, visit, time)
        else { return cancel() }
        visit.enteredList = true
        let changed = list.hovered != hit
        list.hovered = hit
        guard let hit, visit.settled(at: sender.draggingLocation, now: time, changed: changed) else {
            return refresh(visit, time)
        }
        switch hit {
        case .page(let index): list.turn(to: index)
        case .window(let index):
            guard visit.checked >= visit.readyAt, time - visit.checked < PreviewSwitchConstants.sourceCheckInterval
            else { return refresh(visit, time, selecting: true) }
            // The window could close, move or be replaced between a worker result and this event.
            // Recheck just the requested member. Do not act on a stalled call or a released mouse.
            let row = visit.rows[index]
            guard let app = visit.app, catalog.valid([row], for: app, in: visit.context, cancelled: {
                self.visit !== visit || !self.held() || self.now() - time >= PreviewSwitchConstants.sourceCheckInterval
            }), accepts(sender, visit, now()) else { return cancel() }
            let live = list.convert(panel.convertPoint(fromScreen: pointer()), from: nil)
            guard list.hit(at: live) == hit, held() else { return cancel() }
            cancel()
            focus(row.window)
        }
    }
}
