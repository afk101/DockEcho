import AppKit

/// Only the selected AX reference can receive a write. Check its number on demand,
/// not while listing titles, and never require position or size to be writable.
struct SearchWindowMinimize {
    enum Outcome { case confirmed, unavailable, unconfirmed }

    var capable: (AXUIElement) -> Bool = {
        AX.bool($0, "AXFullScreen") == false && AX.isSettable($0, kAXMinimizedAttribute)
    }
    var write = WindowActions.minimize

    func apply(_ result: WindowSearchResult, in context: WindowSearchContext, screens: [MoveDisplay],
               catalog: WindowSearchCatalog, access: WindowPairAccess, windowID: @escaping (AXUIElement) -> CGWindowID,
               allowed: @escaping () -> Bool, finish: @escaping (Outcome) -> Void) {
        let window = result.window, app = result.app
        // The catalog only supplies a location for a known non-minimized state
        // and one unambiguous source, even when drawing diagrams is turned off.
        guard !window.isMinimized, result.location != nil, app.pid > 0, app.pid != getpid(), window.pid == app.pid,
              let source = screens.first(where: { $0.key == result.source }), source.id != 0,
              source.key != String(source.id), source.current(in: screens) != nil,
              let height = context.policy.displays.first?.frame.height,
              allowed(), access.current(app), context.allows(app) else { return finish(.unavailable) }

        let element = window.element
        let members = catalog.windows(app.pid)
        guard members.filter({ CFEqual($0, element) }).count == 1 else { return finish(.unavailable) }
        let target = MoveTarget(element: element, pid: app.pid, windowID: windowID(element))
        guard target.windowID != 0 else { return finish(.unavailable) }

        func sameTarget(beforeWrite: Bool) -> Bool {
            guard allowed(), access.current(app), app.process?.isHidden != true else { return false }
            let live = catalog.windows(app.pid)
            // Minimizing can itself reorder AXWindows. Never use that order for identity.
            guard !beforeWrite || live == members, target.isListed(in: live, currentID: windowID(element)),
                  let frame = catalog.frame(element, app.pid, height),
                  context.source(at: frame)?.id == result.source,
                  WindowSearchLocation(frame: frame, source: result.source, displays: context.policy.displays) != nil
            else { return false }
            return access.current(app) && allowed()
        }

        guard let state = catalog.minimized(element), sameTarget(beforeWrite: true) else { return finish(.unavailable) }
        if state { return finish(.confirmed) }
        guard access.standard(element), access.onDesktop(target), capable(element) else { return finish(.unavailable) }
        // Even a timed-out setter can take effect. Submit once, then trust only
        // a read from this exact member, never the setter's return code.
        var submitted = false
        _ = write(window) {
            guard access.standard(element), capable(element), sameTarget(beforeWrite: true),
                  catalog.minimized(element) == false, access.onDesktop(target), access.current(app),
                  allowed() else { return false }
            submitted = true
            return true
        }
        guard submitted else { return finish(.unavailable) }
        confirm(until: .now() + WindowSearchDefaults.minimizeSettle, read: {
            guard sameTarget(beforeWrite: false), let state = catalog.minimized(element),
                  allowed(), access.current(app), target.isListed(in: catalog.windows(app.pid), currentID: windowID(element))
            else { return nil }
            return state
        }, finish: finish)
    }

    // AppKit can briefly stop answering AX while the animation starts, then
    // return false until it finishes. Don't block the action queue between reads.
    private func confirm(until deadline: DispatchTime, read: @escaping () -> Bool?, finish: @escaping (Outcome) -> Void) {
        WindowMover.queue.asyncAfter(deadline: .now() + WindowSearchDefaults.minimizeReadInterval) {
            guard let minimized = read() else { return finish(.unconfirmed) }
            if minimized { return finish(.confirmed) }
            guard DispatchTime.now() < deadline else { return finish(.unconfirmed) }
            confirm(until: deadline, read: read, finish: finish)
        }
    }
}
