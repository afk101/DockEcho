import AppKit

/// The usable region stays on the hovered screen and off the Dock, including its magnified reach.
struct PreviewPlacement {
    private typealias C = PreviewPanelConstants
    let region: NSRect
    private let anchor: NSRect
    private let orientation: DockOrientation

    init?(visible: NSRect, anchor: NSRect, orientation: DockOrientation) {
        var area = visible.insetBy(dx: C.edge, dy: C.edge)
        switch orientation {
        case .bottom:
            let bottom = max(area.minY, anchor.maxY + C.edge)
            area.size.height = area.maxY - bottom
            area.origin.y = bottom
        case .left:
            let left = max(area.minX, anchor.maxX + C.edge)
            area.size.width = area.maxX - left
            area.origin.x = left
        case .right:
            area.size.width = min(area.maxX, anchor.minX - C.edge) - area.minX
        }
        guard area.size.width >= C.minimumWidth,
              area.size.height >= C.header + C.listHeight + C.padding else { return nil }
        self.region = area
        self.anchor = anchor
        self.orientation = orientation
    }

    /// Next to the icon, on the side away from the screen edge, kept on the same display.
    func frame(for size: NSSize) -> NSRect {
        let x: CGFloat
        let y: CGFloat
        if orientation == .bottom {
            x = min(max(anchor.midX - size.width / 2, region.minX), region.maxX - size.width)
            y = region.minY
        } else {
            x = orientation == .left ? region.minX : region.maxX - size.width
            y = min(max(anchor.midY - size.height / 2, region.minY), region.maxY - size.height)
        }
        return NSRect(x: x, y: y, width: size.width, height: size.height)
    }
}

/// Lays the tiles out in rows; tiles shrink before they wrap onto more rows.
/// Each display starts a row. In automatic mode a crowded grid becomes a list.
struct WindowPreviewLayout {
    private typealias C = PreviewPanelConstants
    let isList: Bool
    let panelSize: NSSize
    let documentSize: NSSize
    let scrollFrame: NSRect
    let tiles: [NSRect]
    let separators: [CGFloat]

    init(counts: [Int], available: NSSize, mode: PreviewMode, size: PreviewSize) {
        let width = available.width - 2 * C.padding - C.scrollGutter
        let height = available.height - C.header - C.padding
        // Reserve room for a non-overlay scrollbar too. Never clip a trailing action button.
        let tileWidth = min(CGFloat(size.rawValue), width)
        let tileHeight = C.tileFooter + C.tileInset + ((tileWidth - 2 * C.tileInset) * C.imageRatio).rounded()
        let columns = min(counts.max() ?? 1, max(1, Int((width + C.tileGap) / (tileWidth + C.tileGap))))
        let rows = counts.reduce(0) { $0 + ($1 + columns - 1) / columns }
        let gridHeight = CGFloat(rows) * tileHeight + CGFloat(rows - counts.count) * C.rowGap
            + CGFloat(counts.count - 1) * C.groupGap
        let crowded = counts.reduce(0, +) > C.maxAutomaticTiles || gridHeight > height
            || tileWidth < CGFloat(PreviewSize.small.rawValue)
        isList = mode == .list || (mode == .automatic && crowded)
        let perRow = isList ? 1 : columns
        let itemHeight = isList ? C.listHeight : min(tileHeight, height)
        let itemWidth = isList ? min(width, C.listWidth) : tileWidth
        var frames = [NSRect]()
        var lines = [CGFloat]()
        var y: CGFloat = 0
        for count in counts {
            if !frames.isEmpty {
                lines.append(y + C.groupGap / 2)
                y += C.groupGap
            }
            for index in 0..<count {
                let column = index % perRow
                if column == 0 && index > 0 { y += itemHeight + C.rowGap }
                frames.append(NSRect(x: CGFloat(column) * (itemWidth + C.tileGap), y: y,
                                     width: itemWidth, height: itemHeight))
            }
            y += itemHeight
        }
        tiles = frames
        separators = lines
        let contentWidth = CGFloat(perRow) * itemWidth + CGFloat(perRow - 1) * C.tileGap
        documentSize = NSSize(width: contentWidth, height: y)
        scrollFrame = NSRect(x: C.padding, y: C.padding, width: contentWidth + (y > height ? C.scrollGutter : 0),
                             height: min(y, height))
        panelSize = NSSize(width: scrollFrame.maxX + C.padding, height: scrollFrame.maxY + C.header)
    }
}
