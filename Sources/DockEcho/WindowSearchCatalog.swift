import AppKit
import ApplicationServices

struct WindowSearchApp {
    let pid: pid_t
    let bundleID: String
    let name: String
    var process: NSRunningApplication?

    @MainActor static func current(frontOnly: Bool) -> [Self] {
        let workspace = NSWorkspace.shared
        let apps = frontOnly ? [workspace.frontmostApplication].compactMap { $0 } : workspace.runningApplications
        return apps.compactMap(eligible)
    }

    static func eligible(_ app: NSRunningApplication) -> Self? {
        guard app.activationPolicy == .regular, !app.isTerminated, app.processIdentifier != getpid(),
              let bundle = app.bundleIdentifier, !bundle.isEmpty else { return nil }
        return Self(pid: app.processIdentifier, bundleID: bundle, name: app.localizedName ?? bundle, process: app)
    }
}

struct WindowSearchResult {
    let app: WindowSearchApp
    let window: WindowInfo
    let source: String
    let screenLabel: String
    var location: WindowSearchLocation?

    func matches(_ terms: [Substring]) -> Bool {
        terms.allSatisfy { app.name.localizedStandardContains($0) || window.title.localizedStandardContains($0) }
    }
}

/// An immutable snapshot of the panel and privacy boundaries, taken on the main thread.
struct WindowSearchContext {
    let policy: PreviewPrivacyPolicy
    let destination: String
    let panel: NSRect

    func allows(_ app: WindowSearchApp) -> Bool {
        app.process?.isTerminated != true &&
            policy.allowsPanel(on: destination, bundleID: app.bundleID, frame: panel)
    }

    /// The largest overlap supplies the filter ID and label. Check *every* source before accepting it.
    func source(at frame: NSRect) -> (id: String, label: String)? {
        guard policy.allowsSource(frame) else { return nil }
        var best = CGFloat.zero
        var match: (String, String)?
        for (index, display) in policy.displays.enumerated() {
            let part = display.frame.intersection(frame)
            guard !part.isEmpty, part.width * part.height > best else { continue }
            best = part.width * part.height
            match = (display.id, display.id == destination ? "本屏" : "屏幕 \(index + 1)")
        }
        return match
    }
}

/// Called once per application off the main thread. Never ask the window server for IDs or pixels.
struct WindowSearchCatalog {
    var windows: (pid_t) -> [AXUIElement] = AX.windows
    var frame: (AXUIElement, pid_t, CGFloat) -> NSRect? = windowFrame
    var minimized: (AXUIElement) -> Bool? = { AX.bool($0, kAXMinimizedAttribute) }
    var title: (AXUIElement) -> String = { AX.string($0, kAXTitleAttribute) ?? "" }

    static func windowFrame(_ element: AXUIElement, pid: pid_t, height: CGFloat) -> NSRect? {
        var owner: pid_t = 0
        guard AXUIElementGetPid(element, &owner) == .success, owner == pid,
              AXUIElementSetMessagingTimeout(element, WindowSearchDefaults.elementTimeout) == .success,
              let size = WindowList.listedSize(element), let origin = AX.point(element) else { return nil }
        return ScreenGeometry.cocoa(fromQuartz: CGRect(origin: origin, size: size), primaryHeight: height)
    }

    func read(_ app: WindowSearchApp, in context: WindowSearchContext,
              cancelled: () -> Bool) -> [WindowSearchResult] {
        guard context.allows(app), !cancelled(), let height = context.policy.displays.first?.frame.height else { return [] }
        var results = [WindowSearchResult]()
        for element in windows(app.pid) {
            if cancelled() { return [] }
            guard let bounds = frame(element, app.pid, height), let source = context.source(at: bounds),
                  !cancelled() else { continue }
            let name = title(element)
            guard !cancelled(), context.allows(app) else { return [] }
            let state = minimized(element)
            let window = WindowInfo(element: element, windowID: 0, pid: app.pid, title: name, isMinimized: state ?? false)
            var verified = bounds
            // A delayed title may arrive after a drag onto a protected display.
            if context.policy.rules.checkSources {
                guard !cancelled(), let latest = frame(element, app.pid, height),
                      context.source(at: latest)?.id == source.id else { continue }
                verified = latest
            }
            // Preserve the existing fallback for search, but never infer a position from unknown state.
            let location = state == false
                ? WindowSearchLocation(frame: verified, source: source.id, displays: context.policy.displays) : nil
            results.append(WindowSearchResult(app: app, window: window, source: source.id,
                                              screenLabel: source.label, location: location))
        }
        return results
    }

    /// Do not fall back to another window of the app, even if its title and frame are identical.
    func stillPresent(_ result: WindowSearchResult, in context: WindowSearchContext) -> Bool {
        let window = result.window
        guard context.allows(result.app), window.pid == result.app.pid,
              windows(window.pid).contains(where: { CFEqual($0, window.element) }) else { return false }
        return sameSource(result, in: context)
    }

    func sameSource(_ result: WindowSearchResult, in context: WindowSearchContext) -> Bool {
        let window = result.window
        guard let height = context.policy.displays.first?.frame.height,
              let bounds = frame(window.element, window.pid, height) else { return false }
        return context.source(at: bounds)?.id == result.source
    }
}
