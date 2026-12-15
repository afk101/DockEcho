import AppKit

enum PairSide: String, CaseIterable {
    case left, right, top, bottom

    var opposite: Self {
        switch self {
        case .left: return .right
        case .right: return .left
        case .top: return .bottom
        case .bottom: return .top
        }
    }
}

/// Work in Quartz points throughout. Subtract the shelf from the display, not a
/// second time from the visible frame if macOS has already reserved that edge.
struct WindowPairArea: Equatable {
    let display: MoveDisplay
    let available: CGRect  // A measured original may touch the last usable point.
    let usable: CGRect

    init?(display: MoveDisplay, reservations: [DockReservation], primaryHeight: CGFloat) {
        let screen = display.frame
        var area = display.visible
        guard display.id != 0, !display.key.isEmpty, !screen.isInfinite,
              screen.contains(area), !area.isEmpty else { return nil }
        let cocoa = ScreenGeometry.cocoa(fromQuartz: screen, primaryHeight: primaryHeight)
        let copies = reservations.filter { $0.screenFrame == cocoa }
        guard copies.count <= 1 else { return nil }
        if let copy = copies.first {
            guard copy.inset.isFinite, copy.inset >= 0,
                  copy.visibleFrame == ScreenGeometry.cocoa(fromQuartz: area, primaryHeight: primaryHeight)
            else { return nil }
            let edge: CGRectEdge
            switch copy.orientation {
            case .bottom: edge = .maxYEdge
            case .left: edge = .minXEdge
            case .right: edge = .maxXEdge
            }
            area = area.intersection(screen.divided(atDistance: ceil(copy.inset), from: edge).remainder)
        }
        // AppKit can acknowledge full visible height yet cap a titled window
        // one point short. Budget that point once, not again above a lower shelf.
        guard !area.isEmpty, area.size.height > 0 else { return nil }
        available = area
        area.size.height = min(area.height, display.visible.height - PreviewDefaults.pairBottomClearance)
        guard area.size.height > 0, !WindowLayout.left.frame(in: area).isEmpty, !WindowLayout.right.frame(in: area).isEmpty
        else { return nil }
        self.display = display
        usable = area
    }

    func half(_ side: PairSide) -> CGRect {
        switch side {
        case .left: return WindowLayout.left.frame(in: usable)
        case .right: return WindowLayout.right.frame(in: usable)
        case .top, .bottom:
            // Quartz starts at the top. Give any odd point to the bottom window.
            let halves = usable.divided(atDistance: floor(usable.height / 2), from: .minYEdge)
            return side == .top ? halves.slice : halves.remainder
        }
    }

    func split(selected side: PairSide, ratio: PairRatio) -> (selected: CGRect, current: CGRect)? {
        if ratio == .halves {
            let selected = half(side), current = half(side.opposite)
            guard !selected.isEmpty, !current.isEmpty else { return nil }
            return (selected, current)
        }

        // Cut from the current window's edge, not the absolute screen origin.
        // Only its length is rounded; the selected window gets the entire rest.
        let edge: CGRectEdge
        switch side {
        case .left: edge = .maxXEdge
        case .right: edge = .minXEdge
        case .top: edge = .maxYEdge
        case .bottom: edge = .minYEdge
        }
        let length = side == .left || side == .right ? usable.width : usable.height
        let current = floor(length * 2 / 3)
        guard length - current >= 1, current > length - current else { return nil }
        let parts = usable.divided(atDistance: current, from: edge)
        return (parts.remainder, parts.slice)
    }

    /// AX cannot set a frame atomically. Each step changes exactly one attribute.
    /// When neither operation fits first, move to a corner that fits both sizes.
    func steps(from old: CGRect, to new: CGRect, within bounds: CGRect? = nil) -> [CGRect] {
        if old == new { return [] }
        if old.origin == new.origin || old.size == new.size { return [new] }
        let limit = bounds ?? display.frame
        let moved = CGRect(origin: new.origin, size: old.size)
        if limit.contains(moved) { return [moved, new] }
        let sized = CGRect(origin: old.origin, size: new.size)
        if limit.contains(sized) { return [sized, new] }
        let corner = CGPoint(x: min(old.minX, new.minX), y: min(old.minY, new.minY))
        return [CGRect(origin: corner, size: old.size), CGRect(origin: corner, size: new.size), new]
    }
}
