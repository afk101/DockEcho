import AppKit

extension WindowInfo {
    var previewFrame: NSRect? { AX.frame(element).map(ScreenGeometry.cocoa(fromQuartz:)) }
}

extension PreviewScope {
    /// Do not add AX reads to capture checks when all screens are allowed.
    func includes(_ displayID: @autoclosure () -> CGDirectDisplayID?, on local: CGDirectDisplayID) -> Bool {
        self == .all || (local != kCGNullDirectDisplay && displayID() == local)
    }
}

struct PreviewDisplay {
    let id: CGDirectDisplayID
    let name: String

    static var connected: [PreviewDisplay] {
        NSScreen.screens.map { PreviewDisplay(id: ScreenGeometry.displayID($0), name: $0.localizedName) }
    }

    /// Number first so even truncated, identical monitor names remain distinguishable.
    func label(index: Int, local: CGDirectDisplayID) -> String {
        id == local ? "本屏 · \(name)" : "其他屏 \(index + 1) · \(name)"
    }
}

struct PreviewGroup {
    let label: String
    let windows: [WindowInfo]

    static func make(_ windows: [WindowInfo], local: CGDirectDisplayID, sort: PreviewSort,
                     scope: PreviewScope = .all, minimizedLast: Bool = false,
                     displays: [PreviewDisplay] = PreviewDisplay.connected,
                     displayID: (WindowInfo) -> CGDirectDisplayID? = { displayID(for: $0.previewFrame) }) -> [PreviewGroup] {
        // Snapshot assignment once per window, never query AX from a sort comparator.
        let known = Set(displays.map(\.id))
        var byScreen = [CGDirectDisplayID?: [WindowInfo]]()
        for window in windows {
            let id = displayID(window).flatMap { known.contains($0) ? $0 : nil }
            guard scope.includes(id, on: local) else { continue }
            byScreen[id, default: []].append(window)
        }
        var groups = [PreviewGroup]()
        func append(_ id: CGDirectDisplayID?, label: String) {
            guard var members = byScreen[id] else { return }
            if sort == .title {
                members.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            }
            // Partition the opening snapshot only. Live button updates must not move a tile under the pointer.
            if minimizedLast {
                members = members.filter { !$0.isMinimized } + members.filter(\.isMinimized)
            }
            groups.append(PreviewGroup(label: label, windows: members))
        }
        for (index, display) in displays.enumerated().sorted(by: { $0.element.id == local && $1.element.id != local }) {
            append(display.id, label: display.label(index: index, local: local))
        }
        append(nil, label: "所属屏幕未知")
        return groups
    }

    static func displayID(for frame: NSRect?) -> CGDirectDisplayID? {
        guard let cocoa = frame else { return nil }
        // ScreenGeometry also returns the nearest screen for off-screen windows.
        // That is useful when moving one, but not proof of where it belongs.
        guard let screen = ScreenGeometry.screen(for: cocoa),
              ScreenGeometry.coverage(of: cocoa, on: screen) > 0 else { return nil }
        return ScreenGeometry.displayID(screen)
    }
}

extension SearchWindowMove {
    /// Grouping uses largest overlap. A visible move action needs one unambiguous
    /// source and a different, connected destination. All frames here are Quartz.
    static func previewRoute(for frame: CGRect, to local: CGDirectDisplayID,
                             displays: [MoveDisplay]) -> Self? {
        // MoveUndo can only restore a frame within the source's usable area.
        guard !frame.isEmpty, let from = displays.first(where: { $0.visible.contains(frame) }),
              from.id != local, !displays.contains(where: { $0.id != from.id && $0.frame.intersects(frame) }),
              let to = displays.first(where: { $0.id == local }) else { return nil }
        return Self(from: from.key, to: to.key, displays: displays)
    }

    /// A title or a window-server ID inferred by bounds is not sufficient evidence.
    func offersPreviewMove(_ info: WindowInfo, frame: CGRect) -> Bool {
        let element = info.element
        guard !info.isMinimized, info.windowID != 0, AX.windowID(element) == info.windowID,
              WindowPairAccess().standard(element), AX.bool(element, kAXMinimizedAttribute) == false,
              AX.bool(element, "AXFullScreen") == false,
              AX.isSettable(element, kAXPositionAttribute) else { return false }
        let fits = frame.width <= destination.visible.width && frame.height <= destination.visible.height
        return fits || AX.isSettable(element, kAXSizeAttribute)
    }
}
