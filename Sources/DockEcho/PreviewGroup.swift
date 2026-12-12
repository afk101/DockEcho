import AppKit

extension WindowInfo {
    var previewFrame: NSRect? { AX.frame(element).map(ScreenGeometry.cocoa(fromQuartz:)) }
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
                     displays: [PreviewDisplay] = PreviewDisplay.connected,
                     displayID: (WindowInfo) -> CGDirectDisplayID? = displayID(of:)) -> [PreviewGroup] {
        // Snapshot assignment once per window, never query AX from a sort comparator.
        let known = Set(displays.map(\.id))
        let byScreen = Dictionary(grouping: windows) { window -> CGDirectDisplayID? in
            guard let id = displayID(window), known.contains(id) else { return nil }
            return id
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

    private static func displayID(of window: WindowInfo) -> CGDirectDisplayID? {
        guard let cocoa = window.previewFrame else { return nil }
        // ScreenGeometry also returns the nearest screen for off-screen windows.
        // That is useful when moving one, but not proof of where it belongs.
        guard let screen = ScreenGeometry.screen(for: cocoa),
              ScreenGeometry.coverage(of: cocoa, on: screen) > 0 else { return nil }
        return ScreenGeometry.displayID(screen)
    }
}
