import AppKit

/// 固定区按真实静止图标划分。分隔留白也属于落点，不用等宽格倒推位置。
struct PinDropTrack: Equatable {
    let tiles: ArraySlice<NSRect>
    let edge: DockOrientation
    let area: NSRect

    init(tiles: ArraySlice<NSRect>, edge: DockOrientation, shelf: NSRect, spacing: CGFloat) {
        self.tiles = tiles
        self.edge = edge
        let span = tiles.reduce(NSRect.null) { $0.union($1) }
        if edge == .bottom {
            area = NSRect(x: span.minX - spacing / 2, y: shelf.minY, width: span.width + spacing,
                          height: shelf.height).intersection(shelf)
        } else {
            area = NSRect(x: shelf.minX, y: span.minY - spacing / 2, width: shelf.width,
                          height: span.height + spacing).intersection(shelf)
        }
    }

    func gap(at point: NSPoint) -> Int? {
        guard area.contains(point) else { return nil }
        return tiles.firstIndex { edge == .bottom ? point.x <= $0.midX : point.y >= $0.midY } ?? tiles.endIndex
    }

    func line(before gap: Int) -> NSRect {
        let width = PinOrderStyle.lineWidth
        let start: CGFloat
        if gap == tiles.startIndex {
            start = 0
        } else if gap == tiles.endIndex {
            start = edge.length(of: area) - width
        } else {
            let a = tiles[gap - 1], b = tiles[gap]
            let middle = edge == .bottom ? (a.maxX + b.minX) / 2 - area.minX : area.maxY - (a.minY + b.maxY) / 2
            start = middle - width / 2
        }
        let depth = edge == .bottom ? area.height : area.width
        return edge.strip(in: area, start: start, length: width, distance: 1, thickness: depth - 2)
    }
}

/// 不发布临时顺序。移出本页固定区即作废；松手时不能提交上一帧未指示的位置。
struct PinDrag {
    let source: Int
    let start: NSPoint
    private(set) var pointer: NSPoint?
    private(set) var cancelled = false
    private(set) var gap: Int?

    mutating func update(_ point: NSPoint, in track: PinDropTrack) {
        guard !cancelled else { return }
        guard let next = track.gap(at: point) else {
            cancelled = true
            gap = nil
            return
        }
        guard pointer != nil || hypot(point.x - start.x, point.y - start.y) >= PinOrderStyle.dragSlop else { return }
        pointer = point
        gap = next == source || next == source + 1 ? nil : next
    }

    func release(at point: NSPoint, in track: PinDropTrack) -> Int? {
        guard let gap, track.gap(at: point) == gap else { return nil }
        return gap
    }
}
