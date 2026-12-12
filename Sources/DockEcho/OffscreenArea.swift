import AppKit

/// A single snapshot, entirely in global Quartz points. Never infer a source from
/// the nearest display, an enclosing rectangle, or the Dock-adjusted work area.
struct OffscreenArea: Equatable {
    enum Location { case unknown, visible, outside }

    let displays: [MoveDisplay]
    let destination: WindowPairArea

    init?(displays: [MoveDisplay], key: String, reservations: [DockReservation]) {
        guard let primary = displays.first, primary.frame.origin == .zero,
              Set(displays.map(\.id)).count == displays.count,
              Set(displays.map(\.key)).count == displays.count,
              displays.allSatisfy({ $0.id != 0 && !$0.key.isEmpty && Self.valid($0.frame) &&
                  Self.valid($0.visible) && $0.frame.contains($0.visible) }),
              let screen = displays.first(where: { $0.key == key }),
              let area = WindowPairArea(display: screen, reservations: reservations, primaryHeight: primary.frame.height),
              Self.valid(area.usable) else { return nil }
        self.displays = displays
        destination = area
    }

    private static func valid(_ rect: CGRect) -> Bool {
        !rect.isInfinite && rect.size.width > 0 && rect.size.height > 0 &&
            rect.origin.x.isFinite && rect.origin.y.isFinite && rect.maxX.isFinite && rect.maxY.isFinite &&
            rect.minX < rect.maxX && rect.minY < rect.maxY
    }

    func location(of rect: CGRect?) -> Location {
        guard let rect, Self.valid(rect) else { return .unknown }
        return displays.contains { !$0.frame.intersection(rect).isEmpty } ? .visible : .outside
    }

    var panelArea: NSRect {
        ScreenGeometry.cocoa(fromQuartz: destination.usable, primaryHeight: displays[0].frame.height)
    }

    /// Even a *disconnected* exclusion matters: a fully offscreen window cannot
    /// prove which display it came from. Apply the same unknown-source rule as previews.
    func permits(_ policy: PreviewPrivacyPolicy, app: String? = nil) -> Bool {
        guard policy.allowsSource(nil), policy.displays.count == displays.count,
              policy.allowsPanel(on: destination.display.key, bundleID: app, frame: panelArea) else { return false }
        return zip(displays, policy.displays).allSatisfy { display, privacy in
            display.key == privacy.id &&
                ScreenGeometry.cocoa(fromQuartz: display.frame, primaryHeight: displays[0].frame.height) == privacy.frame
        }
    }

    func placement(for original: CGRect, keepSize: Bool) -> CGRect? {
        let area = destination.usable
        guard location(of: original) == .outside, SearchPanel.placement(in: panelArea) != nil else { return nil }
        let size = CGSize(width: min(original.width, area.width), height: min(original.height, area.height))
        guard !keepSize || size == original.size else { return nil }
        let x = max(area.minX, floor(area.midX - size.width / 2))
        let y = max(area.minY, floor(area.midY - size.height / 2))
        let frame = CGRect(origin: CGPoint(x: x, y: y), size: size)
        return area.contains(frame) ? frame : nil
    }
}
