import AppKit

/// One icon selection, bound to the installation and the uninterrupted preview session.
struct ClickWindowChoice {
    let item: DockItem
    let installation: ApplicationTarget
    let owner: WindowSearchApp
    let context: WindowSearchContext
    let scope: PreviewScope

    struct Row {
        let window: WindowInfo
        let source: String
    }

    var access = WindowPinAccess()
    var number = AX.windowID
    var rows = [Row]()

    static func resolve(_ item: DockItem, context: WindowSearchContext, scope: PreviewScope) -> Self? {
        guard let installation = ApplicationTarget(item),
              let owner = DragWindowCatalog.owner(of: item), owner.process?.isFinishedLaunching == true else { return nil }
        return Self(item: item, installation: installation, owner: owner, context: context, scope: scope)
    }

    /// Use the same frame for privacy and display assignment. An unknown source is not "local".
    private func source(of element: AXUIElement) -> String? {
        guard let height = context.policy.displays.first?.frame.height,
              let frame = access.frame(element, owner.pid, height),
              let source = context.source(at: frame),
              scope == .all || source.id == context.destination else { return nil }
        return source.id
    }

    /// Worker only. Do not ask for titles before filtering, or infer screenshot IDs by position.
    func read(includeSingle: Bool = false, cancelled: () -> Bool) -> [Row] {
        guard !cancelled(), context.allows(owner), access.current(owner),
              let elements = access.windows(owner.pid) else { return [] }
        var seen = Set<AXUIElement>()
        var ids = Set<CGWindowID>()
        var result = [Row]()
        for element in elements {
            if cancelled() { return [] }
            guard seen.insert(element).inserted, let source = source(of: element),
                  !cancelled(), let minimized = access.minimized(element) else { continue }
            let id = number(element)
            guard !cancelled(), id == 0 || ids.insert(id).inserted else { continue }
            let window = WindowInfo(element: element, windowID: id, pid: owner.pid,
                                    title: access.title(element), isMinimized: minimized)
            result.append(Row(window: window, source: source))
        }
        // A slow title read can outlive a move or close. Count only surviving AX members.
        guard result.count > (includeSingle ? 0 : 1), !cancelled(), let live = access.windows(owner.pid) else { return [] }
        return result.filter { !cancelled() && matches($0, among: live) }
    }

    private func matches(_ row: Row, among elements: [AXUIElement]) -> Bool {
        let w = row.window
        let target = MoveTarget(element: w.element, pid: w.pid, windowID: w.windowID)
        return w.pid == owner.pid && target.isListed(in: elements, currentID: number(w.element))
            && source(of: w.element) == row.source
    }

    func current(_ windows: [WindowInfo]) -> Bool {
        guard access.current(owner), let live = access.windows(owner.pid) else { return false }
        return windows.allSatisfy { window in
            guard let row = rows.first(where: { $0.window.isSame(as: window) }),
                  window.pid == owner.pid, window.windowID == row.window.windowID else { return false }
            return matches(row, among: live)
        }
    }

    func groups(on screen: NSScreen, sort: PreviewSort) -> [PreviewGroup] {
        let displays = NSScreen.screens
        let local = ScreenGeometry.displayID(screen)
        let sources = Dictionary(uniqueKeysWithValues: rows.map { ($0.window.element, $0.source) })
        let keys = displays.map(ScreenGeometry.displayKey)
        guard Set(keys).count == keys.count else { return [] }
        let ids = Dictionary(uniqueKeysWithValues: zip(keys, displays.map(ScreenGeometry.displayID)))
        guard rows.allSatisfy({ ids[$0.source] != nil }) else { return [] }
        return PreviewGroup.make(rows.map(\.window), local: local, sort: sort, scope: scope) { window in
            sources[window.element].flatMap { ids[$0] }
        }
    }
}
