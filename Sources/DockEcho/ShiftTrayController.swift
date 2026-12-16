import AppKit
import Carbon.HIToolbox
import Combine

/// 所有屏幕共用一个观察者，和副本数量无关。只保留本次按下后的拖放板版本，不保存内容。
@MainActor final class ShiftTrayController {
    private typealias C = ShiftTrayDefaults
    private final class Drag {
        let board: NSPasteboard
        let initial: Int
        var previous: NSPoint
        var latest: NSPoint
        var moved = false
        var revision: Int?
        var escape: AnyCancellable?
        var watchdog: AnyCancellable?
        var displays: [PreviewPrivacyDisplay]?
        var display: String?
        var visible: NSRect?
        var frame: NSRect?
        var releaseBy: TimeInterval?

        init(board: NSPasteboard, point: NSPoint) {
            self.board = board
            initial = board.changeCount
            previous = point
            latest = point
        }
    }

    private let defaults: UserDefaults
    private let privacy: PreviewPrivacy
    let store: FileTrayStore
    private var subscriptions = Set<AnyCancellable>()
    private var monitor: AnyCancellable?
    private var lastEvent: TimeInterval = 0
    private var drag: Drag?
    private(set) var panel: DockPopoverPanel?
    private var target: ShiftTrayTarget? { panel?.contentView as? ShiftTrayTarget }

    var authorized = { Permissions.accessibilityReported && CGPreflightListenEventAccess() }
    var dragBoard = { NSPasteboard(name: .drag) }
    var held = { NSEvent.pressedMouseButtons & 1 != 0 }
    var shift = { ShiftTrayController.shiftOnly(NSEvent.modifierFlags) }

    private static func shiftOnly(_ flags: NSEvent.ModifierFlags) -> Bool {
        flags.intersection([.shift, .option, .control, .command]) == .shift
    }
    var pointer = { NSEvent.mouseLocation }
    var now = { ProcessInfo.processInfo.systemUptime }
    var visibleFrame: (String) -> NSRect? = { key in
        NSScreen.screens.first { ScreenGeometry.displayKey($0) == key }?.visibleFrame
    }
    var makePanel: (NSView) -> DockPopoverPanel = { DockPopoverPanel(content: $0) }
    var observe: (NSEvent.EventTypeMask, @escaping (NSEvent) -> Void) -> AnyCancellable? = { mask, action in
        guard let token = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: action) else { return nil }
        return AnyCancellable { NSEvent.removeMonitor(token) }
    }

    init(defaults: UserDefaults, privacy: PreviewPrivacy, store: FileTrayStore) {
        self.defaults = defaults
        self.privacy = privacy
        self.store = store
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification, object: defaults)
            .sink { [weak self] _ in self?.refresh() }.store(in: &subscriptions)
        privacy.invalidated.sink { [weak self] in
            self?.cancel()
            self?.refresh()
        }.store(in: &subscriptions)
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.willSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            NSWorkspace.shared.notificationCenter.publisher(for: name)
                .sink { [weak self] _ in self?.cancel() }.store(in: &subscriptions)
        }
    }

    private var allowed: Bool { defaults.canUseShiftTray && !privacy.rules.blocksPreviews && authorized() }

    /// 复用原有偏好检查，在授权恢复后再安装。绝不请求权限，也不拦截事件。
    func refresh() {
        guard allowed else {
            monitor = nil
            cancel()
            return
        }
        guard monitor == nil else { return }
        lastEvent = now()
        monitor = observe([.leftMouseDown, .leftMouseDragged, .leftMouseUp, .flagsChanged]) { [weak self] event in
            self?.receive(event)
        }
    }

    private func receive(_ event: NSEvent) {
        guard monitor != nil, event.timestamp >= lastEvent else { return }
        lastEvent = event.timestamp
        if event.type == .leftMouseDown {
            guard allowed else { return refresh() }
            cancel()
            if held() { drag = Drag(board: dragBoard(), point: pointer()) }
            return
        }
        guard let drag else { return }
        if event.type == .leftMouseUp { return release(drag, withShift: Self.shiftOnly(event.modifierFlags)) }
        if !held() { return release(drag, withShift: shift()) }
        if event.type == .leftMouseDragged { drag.moved = true }
        guard drag.moved, drag.releaseBy == nil else { return }
        let point = pointer()
        // 单按 Shift 不改变行进方向，沿用最近两个不同的位置。
        if point != drag.latest {
            drag.previous = drag.latest
            drag.latest = point
        }
        if drag.revision == nil {
            let revision = drag.board.changeCount
            guard revision != drag.initial else { return }
            guard allowed else { return refresh() }
            guard FileDrop.offersOnlyFiles(drag.board), drag.board.changeCount == revision else { return cancel() }
            drag.revision = revision
            // 只在已确认的文件拖动期间识别系统取消键，不看字符。
            drag.escape = observe(.keyDown) { [weak self, weak drag] key in
                if key.keyCode == kVK_Escape, self?.drag === drag { self?.cancel() }
            }
            guard drag.escape != nil else { return cancel() }
            drag.watchdog = Timer.publish(every: C.poll, on: .main, in: .common).autoconnect()
                .sink { [weak self] _ in self?.check() }
        }
        guard shift() else {
            if panel != nil { cancel() }
            return
        }
        // 屏内落点固定。不要随每一帧鼠标事件查询系统权限、拖放板和全部显示器。
        if let key = drag.display, drag.displays?.contains(where: {
            $0.id == key && NSMouseInRect(point, $0.frame, false)
        }) == true { return }
        guard allowed else { return refresh() }
        guard drag.revision == drag.board.changeCount else { return cancel() }
        place(drag, at: point)
    }

    private func place(_ drag: Drag, at point: NSPoint) {
        let policy = privacy.policy()
        guard drag.displays == nil || drag.displays == policy.displays,
              let display = policy.displays.first(where: { NSMouseInRect(point, $0.frame, false) })
                ?? policy.displays.first(where: { $0.frame.contains(point) }),
              policy.displays.filter({ $0.id == display.id }).count == 1,
              let visible = visibleFrame(display.id) else { return cancel() }
        if display.id == drag.display {
            if visible != drag.visible || panel?.frame != drag.frame { cancel() }
            return
        }
        guard let frame = ShiftTrayTarget.frame(near: point, from: drag.previous, in: visible),
              policy.allowsPanel(on: display.id, frame: frame) else { return cancel() }
        if panel == nil {
            panel = makePanel(ShiftTrayTarget(controller: self))
            panel?.animationBehavior = .none
        }
        target?.disarm()
        drag.displays = policy.displays
        drag.display = display.id
        drag.visible = visible
        drag.frame = frame
        panel?.setFrame(frame, display: true)
        if panel?.isVisible != true { panel?.orderFrontRegardless() }
    }

    /// 鼠标抬起的观察回调有时早于系统正式投放。只给已经命中的目标保留很短的交接时间。
    private func release(_ drag: Drag, withShift: Bool) {
        guard target?.targeted == true else { return cancel() }
        if let deadline = drag.releaseBy {
            if deadline <= now() { cancel() }
            return
        }
        guard withShift, drag.frame?.contains(pointer()) == true else { return cancel() }
        drag.releaseBy = now() + C.releaseGrace
    }

    func check() {
        guard let drag else { return }
        guard allowed else { return refresh() }
        guard drag.board.changeCount == drag.revision else { return cancel() }
        if !held() || drag.releaseBy != nil { return release(drag, withShift: shift()) }
        if let panel {
            guard panel.isVisible, shift() else { return cancel() }
            place(drag, at: pointer())
        }
    }

    func accepts(_ view: ShiftTrayTarget, _ sender: NSDraggingInfo) -> Bool {
        guard let drag, let panel, panel.isVisible, target === view, sender.draggingDestinationWindow === panel,
              allowed, drag.releaseBy.map({ now() < $0 }) ?? shift(),
              sender.draggingPasteboard.name == drag.board.name,
              sender.draggingPasteboard.changeCount == drag.revision, drag.board.changeCount == drag.revision,
              panel.frame == drag.frame, view.bounds.contains(view.convert(sender.draggingLocation, from: nil)),
              let key = drag.display, visibleFrame(key) == drag.visible else { return false }
        let policy = privacy.policy()
        return policy.displays == drag.displays && policy.allowsPanel(on: key, frame: panel.frame)
    }

    func dismiss(_ view: ShiftTrayTarget) {
        if view === target { cancel() }
    }

    private func cancel() {
        drag = nil
        target?.disarm()
        panel?.orderOut(nil)
        panel = nil
    }
}
