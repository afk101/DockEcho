import AppKit
import ApplicationServices

/// Private but long-standing API (used by most window managers): the CGWindowID behind an AX window.
@_silgen_name("_AXUIElementGetWindow")
@discardableResult
private func _AXUIElementGetWindow(_ element: AXUIElement, _ id: UnsafeMutablePointer<CGWindowID>) -> AXError

extension AX {
    static func attribute(_ el: AXUIElement, _ attr: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(el, attr as CFString, &value) == .success ? value : nil
    }

    static func element(_ el: AXUIElement, _ attr: String) -> AXUIElement? {
        guard let value = attribute(el, attr), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    static func children(_ el: AXUIElement) -> [AXUIElement] {
        attribute(el, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }

    static func url(_ el: AXUIElement) -> URL? {
        guard let value = attribute(el, kAXURLAttribute) else { return nil }
        if let url = value as? URL { return url }
        if let string = value as? String { return URL(string: string) }
        return nil
    }

    /// Frame in Quartz coordinates (top-left origin).
    static func frame(_ el: AXUIElement) -> CGRect? {
        guard let p = point(el), let s = size(el) else { return nil }
        return CGRect(origin: p, size: s)
    }

    @discardableResult
    static func setBool(_ el: AXUIElement, _ attr: String, _ value: Bool) -> Bool {
        AXUIElementSetAttributeValue(el, attr as CFString, NSNumber(value: value)) == .success
    }

    @discardableResult
    static func perform(_ el: AXUIElement, _ action: String) -> Bool {
        AXUIElementPerformAction(el, action as CFString) == .success
    }

    static func windowID(_ el: AXUIElement) -> CGWindowID {
        var id: CGWindowID = 0
        _AXUIElementGetWindow(el, &id)
        return id
    }
}

/// A window shown in the previews.
struct WindowInfo {
    let element: AXUIElement
    let windowID: CGWindowID      // 0 when unknown
    let pid: pid_t
    let title: String
    let isMinimized: Bool

    var screen: NSScreen? {
        guard let frame = AX.frame(element) else { return nil }
        return ScreenGeometry.screen(for: ScreenGeometry.cocoa(fromQuartz: frame))
    }

    var isFullScreen: Bool { AX.bool(element, "AXFullScreen") == true }

    func isSame(as other: WindowInfo) -> Bool { CFEqual(element, other.element) }
}

enum WindowList {
    /// Shared window eligibility, without looking up an ID or reading a title.
    static func listedSize(_ w: AXUIElement) -> CGSize? {
        guard AX.string(w, kAXRoleAttribute) == kAXWindowRole else { return nil }
        let subrole = AX.string(w, kAXSubroleAttribute)
        guard subrole == kAXStandardWindowSubrole || subrole == kAXDialogSubrole,
              let size = AX.size(w), size.width >= 60, size.height >= 40 else { return nil }
        return size
    }

    /// Standard windows and dialogs of an app, minimized ones included.
    /// The Accessibility API only exposes the windows of the current Space.
    static func windows(of app: NSRunningApplication, includeTitle: Bool = true) -> [WindowInfo] {
        let pid = app.processIdentifier
        var candidates: [(id: CGWindowID, bounds: CGRect)]?   // loaded only if needed
        var used = Set<CGWindowID>()
        return AX.windows(of: pid).compactMap { w in
            guard listedSize(w) != nil else { return nil }
            let minimized = AX.bool(w, kAXMinimizedAttribute) ?? false

            // The window id comes from a private call; if it gives nothing, match the window
            // with the window server's list by owner and frame (both use Quartz coordinates).
            var id = AX.windowID(w)
            // Title-free mouse gestures use AX identity and do not need a server-wide list.
            if includeTitle, id == 0, !minimized, let frame = AX.frame(w) {
                if candidates == nil { candidates = serverWindows(of: pid) }
                if let match = candidates?.first(where: { c in
                    !used.contains(c.id)
                        && abs(c.bounds.minX - frame.minX) < 2 && abs(c.bounds.minY - frame.minY) < 2
                        && abs(c.bounds.width - frame.width) < 2 && abs(c.bounds.height - frame.height) < 2
                }) {
                    id = match.id
                }
            }
            if id != 0 { used.insert(id) }

            return WindowInfo(element: w,
                              windowID: id,
                              pid: pid,
                              title: includeTitle ? AX.string(w, kAXTitleAttribute) ?? "" : "",
                              isMinimized: minimized)
        }
    }

    /// Normal-level windows of a process, as the window server lists them (needs no permission
    /// for ids and bounds).
    private static func serverWindows(of pid: pid_t) -> [(id: CGWindowID, bounds: CGRect)] {
        guard let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return [] }
        return list.compactMap { info in
            guard (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid,
                  (info[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  let number = info[kCGWindowNumber as String] as? NSNumber,
                  let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary)
            else { return nil }
            return (number.uint32Value, bounds)
        }
    }

    static func contains(_ window: WindowInfo) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: window.pid) else { return false }
        return windows(of: app).contains { $0.isSame(as: window) }
    }
}

enum WindowLayout {
    case left, right, maximize

    /// Split at a whole point so an odd width has no gaps or overlap.
    func frame(in visible: NSRect) -> NSRect {
        let halves = visible.divided(atDistance: floor(visible.width / 2), from: .minXEdge)
        switch self {
        case .left: return halves.slice
        case .right: return halves.remainder
        case .maximize: return visible
        }
    }

    /// Transfer the relative center between visible frames, then clamp to the destination.
    static func movedFrame(_ current: NSRect, from: NSRect, to: NSRect) -> NSRect {
        let w = min(current.width, to.width)
        let h = min(current.height, to.height)
        let rx = from.width > 0 ? (current.midX - from.minX) / from.width : 0.5
        let ry = from.height > 0 ? (current.midY - from.minY) / from.height : 0.5
        let x = min(max(to.minX + rx * to.width - w / 2, to.minX), to.maxX - w)
        let y = min(max(to.minY + ry * to.height - h / 2, to.minY), to.maxY - h)
        return NSRect(x: x, y: y, width: w, height: h)
    }
}

enum WindowActions {
    enum FocusOrder { case applicationFirst, windowFirst, keyboardChoice }

    // Only the latest selection may repeat its raise, even within the same app.
    private static var focusGeneration: UInt = 0

    /// Presses the window's close button. Returns false if it has none.
    @discardableResult
    static func close(_ window: WindowInfo) -> Bool {
        guard let button = AX.element(window.element, kAXCloseButtonAttribute) else { return false }
        return AX.perform(button, kAXPressAction)
    }

    @discardableResult
    static func minimize(_ window: WindowInfo, ifCurrent: () -> Bool = { true }) -> Bool {
        // A selection can change during either synchronous AX read.
        guard !window.isFullScreen, AX.bool(window.element, kAXMinimizedAttribute) == false,
              ifCurrent() else { return false }
        return AX.setBool(window.element, kAXMinimizedAttribute, true)
    }

    /// Returns the number of newly minimized windows.
    @discardableResult
    static func minimizeAll(_ windows: [WindowInfo]) -> Int {
        windows.filter { minimize($0) }.count
    }

    @discardableResult
    static func restore(_ window: WindowInfo) -> Bool {
        guard AX.bool(window.element, kAXMinimizedAttribute) == true else { return false }
        return AX.setBool(window.element, kAXMinimizedAttribute, false)
    }

    /// Brings the window to the front on `screen`: un-minimizes it, moves it there if it is on
    /// another display, activates its app and raises it above the app's other windows.
    /// Omit the destination to activate the window on its original display.
    /// A pinned selection can be invalidated between activation and the delayed raise.
    static func focus(_ window: WindowInfo, onto screen: NSScreen? = nil, request: MoveUndo.Request? = nil,
                      order: FocusOrder = .applicationFirst, allowed: (() -> Bool)? = nil) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard AX.string(window.element, kAXRoleAttribute) == kAXWindowRole,
              let app = NSRunningApplication(processIdentifier: window.pid), allowed?() != false else { return }
        focusGeneration &+= 1
        let generation = focusGeneration
        let hidden = app.isHidden
        if hidden { app.unhide() }
        let restored = restore(window)
        if let allowed {
            guard !window.isMinimized || restored else { return }
            // Restoring can take time or put a window back on a different display.
            if (hidden || restored) && !allowed() { return }
        }
        if let screen {
            move(window, onto: screen, request: request)
        }
        if order != .applicationFirst {
            // An app-level activation can otherwise briefly focus the previous same-title window.
            guard AX.perform(window.element, kAXRaiseAction), allowed?() != false else { return }
            markFocused(window.element)
        }
        let owner = AXUIElementCreateApplication(window.pid)
        if order == .keyboardChoice {
            // AXFrontmost can restore the previous key window even after AXRaise. Only
            // activate the running owner once it reports the exact selection as focused.
            if !app.isActive {
                guard let selected = AX.element(owner, kAXFocusedWindowAttribute),
                      CFEqual(selected, window.element), allowed?() != false,
                      app.activate(options: []), allowed?() != false else { return }
                AX.perform(window.element, kAXRaiseAction)
            }
        } else {
            AX.setBool(owner, kAXFrontmostAttribute, true)
            if order == .applicationFirst { raise(window.element) }
        }
        // Some apps reorder their windows while they activate: raise once more when that has settled.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            guard generation == focusGeneration, app.isActive,
                  AX.bool(window.element, kAXMinimizedAttribute) == false, allowed?() != false else { return }
            raise(window.element)
        }
    }

    /// Place a resizable window in the target's usable area, without entering full screen.
    @discardableResult
    static func arrange(_ window: WindowInfo, to layout: WindowLayout, on screen: NSScreen) -> Bool {
        let el = window.element
        guard !window.isFullScreen, AX.isSettable(el, kAXPositionAttribute),
              AX.isSettable(el, kAXSizeAttribute),
              let display = ScreenGeometry.screen(withID: ScreenGeometry.displayID(screen)) else { return false }
        restore(window)
        guard apply(layout.frame(in: display.visibleFrame), to: el) else { return false }
        focus(window)
        return true
    }

    private static func raise(_ el: AXUIElement) {
        AX.perform(el, kAXRaiseAction)
        markFocused(el)
    }

    /// One exact AX action. Never activate an application or retry over a later user selection.
    static func raiseInPlace(_ element: AXUIElement) -> Bool {
        dispatchPrecondition(condition: .onQueue(.main))
        guard AX.perform(element, kAXRaiseAction) else { return false }
        focusGeneration &+= 1
        return true
    }

    /// No restore, move, reopen or delayed raise. The return shortcut waits for
    /// the destination to settle before it can activate the running owner.
    static func prepareInPlace(_ element: AXUIElement) -> Bool {
        guard raiseInPlace(element) else { return false }
        markFocused(element)
        return true
    }

    static func activatePrepared(_ window: PairWindow) -> Bool {
        let target = window.target
        let owner = AXUIElementCreateApplication(target.pid)
        guard let app = window.owner.process, !app.isTerminated, app.processIdentifier == target.pid,
              AXUIElementSetMessagingTimeout(owner, MoveUndoDefaults.elementTimeout) == .success,
              let selected = AX.element(owner, kAXFocusedWindowAttribute), CFEqual(selected, target.element),
              let main = AX.element(owner, kAXMainWindowAttribute), CFEqual(main, target.element),
              AX.windowID(selected) == target.windowID else { return false }
        return app.activate(options: [])
    }

    /// No restore, move, reopen or delayed second raise during a file drag.
    /// Raise the selected AX member first: a vanished target must not activate its app.
    static func focusDuringDrag(_ window: WindowInfo) {
        guard !window.isMinimized, prepareInPlace(window.element) else { return }
        AX.setBool(AXUIElementCreateApplication(window.pid), kAXFrontmostAttribute, true)
    }

    private static func markFocused(_ el: AXUIElement) {
        AX.setBool(el, kAXMainAttribute, true)
        AX.setBool(el, kAXFocusedAttribute, true)
    }

    /// Moves a window to `screen`, keeping its size (shrunk if needed) and its relative place.
    static func move(_ window: WindowInfo, onto screen: NSScreen, request: MoveUndo.Request?,
                     screens: [NSScreen] = NSScreen.screens) {
        let el = window.element
        let id = ScreenGeometry.displayID(screen)
        guard !window.isFullScreen, let display = screens.first(where: { ScreenGeometry.displayID($0) == id }),
              let q = AX.frame(el) else { return }
        let current = ScreenGeometry.cocoa(fromQuartz: q)
        let source = ScreenGeometry.screen(for: current, in: screens)
        if let source, ScreenGeometry.displayID(source) == id { return }
        guard AX.isSettable(el, kAXPositionAttribute) else { return }

        let to = display.visibleFrame
        let frame = WindowLayout.movedFrame(current, from: source?.visibleFrame ?? to, to: to)
        apply(frame, to: el) {
            guard let request, let moved = AX.frame(el) else { return }
            let target = MoveTarget(element: el, pid: window.pid, windowID: window.windowID)
            request.completed(target, before: q, after: moved, at: ProcessInfo.processInfo.systemUptime)
        }
    }

    @discardableResult
    private static func apply(_ frame: NSRect, to el: AXUIElement, positioned: (() -> Void)? = nil) -> Bool {
        let target = ScreenGeometry.quartz(fromCocoa: frame)
        guard AX.set(el, position: target.origin) else { return false }
        let resized = AX.set(el, size: target.size)
        guard AX.set(el, position: target.origin) else { return false } // the size may have been clamped on the old display
        positioned?()
        return resized
    }
}
