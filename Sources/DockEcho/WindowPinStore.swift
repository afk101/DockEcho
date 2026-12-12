import AppKit
import ApplicationServices

/// Keep the original process and AX reference, never a title, frame or WindowServer ID.
struct WindowPin: Identifiable {
    let id = UUID()
    let app: WindowSearchApp
    let element: AXUIElement
    var alias = ""

    func matches(_ other: WindowPin) -> Bool {
        app.pid == other.app.pid && app.bundleID == other.app.bundleID &&
            app.process == other.app.process && CFEqual(element, other.element)
    }

    static func normalized(_ text: String) -> String? {
        let value = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return value.count <= WindowPinDefaults.aliasLimit ? value : nil
    }
}

struct WindowPins {
    private(set) var entries = [WindowPin]()
    var full: Bool { entries.count >= WindowPinDefaults.capacity }

    @discardableResult
    mutating func save(_ target: WindowPin, alias: String) -> Bool {
        guard let name = WindowPin.normalized(alias) else { return false }
        if let index = entries.firstIndex(where: { $0.matches(target) }) {
            entries[index].alias = name
        } else {
            guard !full else { return false }
            var pin = target
            pin.alias = name
            entries.append(pin)
        }
        return true
    }

    mutating func remove(_ id: UUID) { entries.removeAll { $0.id == id } }
}

struct WindowPinRow {
    let pin: WindowPin
    let result: WindowSearchResult
}

/// No fallback to a similar name, a preview's inferred ID, or the app's front window.
struct WindowPinAccess {
    enum Check {
        case available(WindowPinRow)
        case closed, unavailable
    }

    var current: (WindowSearchApp) -> Bool = { app in
        guard let process = app.process, !process.isTerminated, process.processIdentifier == app.pid,
              process.bundleIdentifier == app.bundleID, process.activationPolicy == .regular else { return false }
        return NSRunningApplication(processIdentifier: app.pid) == process
    }
    var windows: (pid_t) -> [AXUIElement]? = AX.knownWindows
    var frame: (AXUIElement, pid_t, CGFloat) -> NSRect? = WindowSearchCatalog.windowFrame
    var title: (AXUIElement) -> String = { AX.string($0, kAXTitleAttribute) ?? "" }
    var minimized: (AXUIElement) -> Bool? = { AX.bool($0, kAXMinimizedAttribute) }

    func sameSource(_ row: WindowPinRow, in context: WindowSearchContext) -> Bool {
        guard let height = context.policy.displays.first?.frame.height,
              let bounds = frame(row.pin.element, row.pin.app.pid, height) else { return false }
        return context.source(at: bounds)?.id == row.result.source
    }

    /// Match the exact AX member *before* asking for any label. The shared frame reader
    /// also verifies the element PID, window role and size. Check all intersected displays.
    func inspect(_ pin: WindowPin, in context: WindowSearchContext, label: Bool = false,
                 cancelled: () -> Bool = { false }) -> Check {
        let app = pin.app
        guard !cancelled() else { return .unavailable }
        guard current(app) else { return .closed }
        guard context.allows(app), let height = context.policy.displays.first?.frame.height,
              let elements = windows(app.pid), !cancelled() else { return .unavailable }
        guard elements.contains(where: { CFEqual($0, pin.element) }) else { return .closed }
        guard let bounds = frame(pin.element, app.pid, height), let source = context.source(at: bounds),
              !cancelled(), let state = minimized(pin.element), !cancelled() else { return .unavailable }
        var name = ""
        if label {
            name = pin.alias.isEmpty ? title(pin.element) : pin.alias
            guard !cancelled(), let latest = frame(pin.element, app.pid, height),
                  context.source(at: latest)?.id == source.id else { return .unavailable }
        }
        guard !cancelled(), current(app) else { return .unavailable }
        let window = WindowInfo(element: pin.element, windowID: 0, pid: app.pid, title: name, isMinimized: state)
        let result = WindowSearchResult(app: app, window: window, source: source.id, screenLabel: source.label)
        return .available(WindowPinRow(pin: pin, result: result))
    }
}
