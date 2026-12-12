import AppKit

/// A title is only a label. Keep the original AX object and its location for this drag.
struct DragWindowRow {
    let window: WindowInfo
    let frame: NSRect
}

struct DragWindowCatalog {
    var access = WindowPinAccess()

    /// One running installation only. Do not fall back to a process with the same bundle ID.
    static func owner(of item: DockItem) -> WindowSearchApp? {
        guard item.kind == .app, item.isRunning, let target = ApplicationTarget(item) else { return nil }
        let matches = NSRunningApplication.runningApplications(withBundleIdentifier: item.id).compactMap { app -> WindowSearchApp? in
            guard let url = app.bundleURL, url.resolvingSymlinksInPath().path == target.url.path else { return nil }
            return WindowSearchApp.eligible(app)
        }
        return matches.count == 1 ? matches.first : nil
    }

    func available(_ app: WindowSearchApp, in context: WindowSearchContext) -> Bool {
        context.allows(app) && access.current(app) && app.process?.isHidden != true
    }

    /// Stricter than ordinary previews: a window must fit wholly on the copy's display.
    private func localFrame(_ element: AXUIElement, app: WindowSearchApp, in context: WindowSearchContext) -> NSRect? {
        guard let height = context.policy.displays.first?.frame.height,
              let frame = access.frame(element, app.pid, height), !frame.isEmpty,
              context.source(at: frame)?.id == context.destination,
              context.policy.allowsPanel(on: context.destination, bundleID: app.bundleID, frame: frame),
              access.minimized(element) == false else { return nil }
        return frame
    }

    /// Called on a worker. Do not read a title before establishing the source boundary.
    func read(_ app: WindowSearchApp, in context: WindowSearchContext, cancelled: () -> Bool) -> [DragWindowRow] {
        guard !cancelled(), available(app, in: context), let elements = access.windows(app.pid) else { return [] }
        var rows = [DragWindowRow]()
        for element in elements {
            if cancelled() { return [] }
            guard let frame = localFrame(element, app: app, in: context), !cancelled() else { continue }
            let title = access.title(element)
            let window = WindowInfo(element: element, windowID: 0, pid: app.pid, title: title, isMinimized: false)
            rows.append(DragWindowRow(window: window, frame: frame))
        }
        return valid(rows, for: app, in: context, cancelled: cancelled) ? rows : []
    }

    /// Check the same members, not the same row numbers. Never shift the selection onto a neighbor.
    func valid(_ rows: [DragWindowRow], for app: WindowSearchApp, in context: WindowSearchContext,
               cancelled: () -> Bool) -> Bool {
        guard !rows.isEmpty, !cancelled(), available(app, in: context),
              let live = access.windows(app.pid) else { return false }
        return rows.allSatisfy { row in
            !cancelled() && row.window.pid == app.pid && live.contains(where: { CFEqual($0, row.window.element) })
                && localFrame(row.window.element, app: app, in: context) == row.frame
        } && !cancelled() && available(app, in: context)
    }
}
