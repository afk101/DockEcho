import AppKit

/// A fresh snapshot for one gesture. Keep identities, never stale window operations, between gestures.
struct MouseWindow {
    enum Operation { case focus, minimize, maximize }

    let id: AnyHashable
    let isFocused: Bool
    let isMinimized: Bool
    let perform: @MainActor (Operation) -> Bool

    static func matches(_ app: NSRunningApplication, _ item: DockItem) -> Bool {
        !app.isTerminated && app.isFinishedLaunching && app.bundleIdentifier == item.id &&
            app.bundleURL?.standardizedFileURL.path == item.url.standardizedFileURL.path
    }

    @MainActor static func list(for item: DockItem) -> [MouseWindow] {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: item.id)
            .filter { matches($0, item) }
        guard let app = apps.first(where: \.isActive) ?? apps.first, Permissions.accessibility else { return [] }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        let focused = AX.element(element, kAXFocusedWindowAttribute)
        return WindowList.windows(of: app, includeTitle: false).map { window in
            MouseWindow(id: window.element, isFocused: focused == window.element,
                        isMinimized: window.isMinimized) { operation in
                guard !app.isTerminated, Permissions.accessibility,
                      AX.bool(window.element, kAXMinimizedAttribute) == window.isMinimized else { return false }
                switch operation {
                case .focus:
                    WindowActions.focus(window)
                    return true
                case .minimize:
                    guard app.isActive, AX.element(element, kAXFocusedWindowAttribute) == window.element
                    else { return false }
                    return WindowActions.minimize(window)
                case .maximize:
                    guard let screen = window.screen else { return false }
                    return WindowActions.arrange(window, to: .maximize, on: screen)
                }
            }
        }
    }
}

/// AX often returns the most recently raised window first. Preserve the order of surviving windows.
private struct MouseWindowCycle {
    private var order: [AnyHashable] = []
    private var last: AnyHashable?
    private var reported: AnyHashable?
    private var switchedAt: TimeInterval = 0

    @MainActor mutating func step(_ windows: [MouseWindow], forward: Bool) {
        let ids = windows.map(\.id)
        let available = Set(ids)
        order.removeAll { !available.contains($0) }
        var known = Set(order)
        order += ids.filter { known.insert($0).inserted }
        guard order.count > 1 else { last = nil; return }

        let now = ProcessInfo.processInfo.systemUptime
        let focused = windows.first(where: \.isFocused)?.id
        // Rapid ticks can arrive before AX reports the preceding raise.
        let pending = now - switchedAt < MouseShortcutConstants.focusSettle && reported == focused
        let current = (pending ? last : nil) ?? focused
        let start = current.flatMap { order.firstIndex(of: $0) } ?? (forward ? -1 : 0)
        let next = order[(start + (forward ? 1 : -1) + order.count) % order.count]
        guard let target = windows.first(where: { $0.id == next }), target.perform(.focus) else {
            last = nil
            return
        }
        last = next
        reported = focused
        switchedAt = now
    }
}

@MainActor final class MouseActions {
    // All Dock copies can restore a window minimized by another copy.
    static let shared = MouseActions()

    var activate = DockActions.activate
    var newWindow = DockActions.openNewWindow
    var reveal: (URL) -> Void = { NSWorkspace.shared.activateFileViewerSelecting([$0]) }
    var isActive: (DockItem) -> Bool = { item in
        guard let app = NSWorkspace.shared.frontmostApplication else { return false }
        return MouseWindow.matches(app, item)
    }
    var windows: @MainActor (DockItem) -> [MouseWindow] = MouseWindow.list

    private var minimized: [URL: AnyHashable] = [:]
    private var cycle = MouseWindowCycle()

    /// Keep the origin as well as the action: an explicit front-app "activate" wins too.
    func singleClick(for item: DockItem, in defaults: UserDefaults, plain: Bool = true)
        -> (action: MouseAction, choose: Bool) {
        let active = MouseGesture.activeClick.action(in: defaults)
        if active != .off, (active == .toggleMinimize && minimized[item.url] != nil) || isActive(item) {
            return (active, false)
        }
        let action = MouseGesture.click.action(in: defaults)
        return (action, plain && action == .activate && item.isRunning && defaults.chooseWindowOnClick)
    }

    func perform(_ action: MouseAction, for item: DockItem, on screen: NSScreen?) {
        guard item.kind == .app, item.installationCurrent else { return }
        switch action {
        case .off: break
        case .activate: activate(item, screen)
        case .reveal:
            guard AppLaunch.matches(item) else { return }
            reveal(item.url)
        case .newWindow:
            guard let request = AppLaunch.newWindow(for: item.id), request.isAvailable(for: item) else { return }
            _ = newWindow(item)
        case .originalScreen:
            let list = windows(item)
            guard let target = preferred(in: list) ?? list.first else { return activate(item, nil) }
            _ = target.perform(.focus)
        case .maximize:
            _ = preferred(in: windows(item))?.perform(.maximize)
        case .toggleMinimize:
            toggleMinimize(item)
        case .previousWindow, .nextWindow:
            cycle.step(windows(item), forward: action == .nextWindow)
        }
    }

    private func preferred(in list: [MouseWindow]) -> MouseWindow? {
        list.first { $0.isFocused && !$0.isMinimized } ?? list.first { !$0.isMinimized }
    }

    private func toggleMinimize(_ item: DockItem) {
        let list = windows(item)
        if let id = minimized.removeValue(forKey: item.url) {
            // A stale restore must not turn into a minimize of the new front window.
            guard let target = list.first(where: { $0.id == id && $0.isMinimized }) else { return }
            if !target.perform(.focus) { minimized[item.url] = id }
            return
        }
        guard isActive(item) else { return activate(item, nil) }
        guard let target = list.first(where: { $0.isFocused && !$0.isMinimized }),
              target.perform(.minimize) else { return }
        minimized[item.url] = target.id
    }
}
