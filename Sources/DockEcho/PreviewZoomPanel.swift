import AppKit

/// A click-through enlargement. Neither the hovered tile nor its controls move.
final class PreviewZoomPanel: DockPopoverPanel {
    private typealias C = PreviewZoomConstants
    private let imageView = NSImageView()

    init() {
        let backdrop = NSVisualEffectView()
        backdrop.material = .popover
        backdrop.state = .active
        backdrop.applyDockPopoverCorners()
        backdrop.addSubview(imageView)
        super.init(content: backdrop)
        ignoresMouseEvents = true
        imageView.imageScaling = .scaleProportionallyUpOrDown
    }

    func clear() {
        orderOut(nil)
        imageView.image = nil
    }

    /// Keep the same panel, image bounds, stacking order and keyboard focus.
    func replaceImage(_ image: CGImage) {
        imageView.image = NSImage(cgImage: image, size: .zero)
    }

    func present(_ image: CGImage, beside tile: PreviewTileView, in region: NSRect, list: Bool,
                 allowed: (NSRect) -> Bool) {
        guard let window = tile.window else { return }
        let anchor = window.convertToScreen(tile.convert(tile.visibleRect, to: nil))
        let size = NSSize(width: image.width, height: image.height)
        guard let rect = Self.frame(image: size, anchor: anchor, panel: window.frame, region: region,
                                    minimum: list ? C.minimumSide : tile.bounds.width), allowed(rect) else { return }
        appearance = window.appearance
        setFrame(rect, display: false)
        imageView.frame = NSRect(origin: .zero, size: rect.size).insetBy(dx: C.margin, dy: C.margin)
        replaceImage(image)
        orderFrontRegardless()
    }

    /// Prefer space outside the panel. On a small display allow overlap with other rows,
    /// never with the hovered tile. An image smaller than the thumbnail is not a zoom.
    static func frame(image: NSSize, anchor: NSRect, panel: NSRect, region: NSRect, minimum: CGFloat) -> NSRect? {
        let gap = PreviewPanelConstants.edge
        let border = 2 * C.margin
        for avoid in [panel, anchor] {
            let above = region.maxY - avoid.maxY - gap
            let below = avoid.minY - gap - region.minY
            let left = avoid.minX - gap - region.minX
            let right = region.maxX - avoid.maxX - gap
            let limit = C.maxSide / max(image.width, image.height)
            let vertical = min(limit, (region.width - border) / image.width, (max(above, below) - border) / image.height)
            let horizontal = min(limit, (max(left, right) - border) / image.width, (region.height - border) / image.height)
            let scale = max(vertical, horizontal)
            let w = floor(image.width * scale) + border, h = floor(image.height * scale) + border
            guard max(w, h) - border > minimum else { continue }
            if vertical >= horizontal {
                let x = min(max(anchor.midX - w / 2, region.minX), region.maxX - w)
                return NSRect(x: x, y: above >= below ? avoid.maxY + gap : avoid.minY - gap - h, width: w, height: h)
            }
            let y = min(max(anchor.midY - h / 2, region.minY), region.maxY - h)
            return NSRect(x: right >= left ? avoid.maxX + gap : avoid.minX - gap - w, y: y, width: w, height: h)
        }
        return nil
    }
}
