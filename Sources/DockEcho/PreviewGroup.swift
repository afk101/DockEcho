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
                     scope: PreviewScope = .all,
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
