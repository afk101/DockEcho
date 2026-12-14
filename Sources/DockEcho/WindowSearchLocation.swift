import AppKit

/// Keep only proportions from the accepted Cocoa snapshot, not global coordinates or pixels.
struct WindowSearchLocation {
    let relative: NSRect
    let aspectRatio: CGFloat

    init?(frame: NSRect, source: String, displays: [PreviewPrivacyDisplay]) {
        guard Self.valid(frame), !source.isEmpty else { return nil }
        // The search filter may use the largest overlap. A diagram needs one unambiguous screen.
        let candidates = displays.filter { $0.id == source || !$0.frame.intersection(frame).isEmpty }
        guard candidates.count == 1, let display = candidates.first, display.id == source,
              Self.valid(display.frame), display.frame.contains(frame) else { return nil }
        let screen = display.frame
        relative = NSRect(x: (frame.minX - screen.minX) / screen.width,
                          y: (frame.minY - screen.minY) / screen.height,
                          width: frame.width / screen.width, height: frame.height / screen.height)
        aspectRatio = screen.width / screen.height
        guard aspectRatio.isFinite, aspectRatio > 0, Self.valid(relative) else { return nil }
    }

    private static func valid(_ frame: NSRect) -> Bool {
        !frame.isInfinite && frame.size.width > 0 && frame.size.height > 0 &&
            frame.minX.isFinite && frame.minY.isFinite && frame.maxX.isFinite && frame.maxY.isFinite &&
            frame.minX < frame.maxX && frame.minY < frame.maxY
    }
}

extension WindowSearchLocation {
    private typealias L = WindowSearchLocationLayout

    var label: String {
        let positions = L.positions
        let x = min(positions.count - 1, Int(relative.midX * CGFloat(positions.count)))
        let y = min(positions.count - 1, Int(relative.midY * CGFloat(positions.count)))
        return "窗口位置：" + positions[y][x]
    }

    /// The view, like the snapshot, is unflipped. Keep small windows legible even at a corner.
    func outlines(in bounds: NSRect) -> (screen: NSRect, window: NSRect) {
        let area = bounds.insetBy(dx: L.stroke / 2, dy: L.stroke / 2)
        let width = max(L.minimumScreenSide, min(area.width, area.height * aspectRatio))
        let height = max(L.minimumScreenSide, min(area.height, area.width / aspectRatio))
        let screen = NSRect(x: area.midX - width / 2, y: area.midY - height / 2, width: width, height: height)
        let inside = screen.insetBy(dx: L.padding, dy: L.padding)
        let w = max(L.minimumWindowSide, relative.width * inside.width)
        let h = max(L.minimumWindowSide, relative.height * inside.height)
        let x = inside.minX + relative.midX * inside.width - w / 2
        let y = inside.minY + relative.midY * inside.height - h / 2
        let window = NSRect(x: min(inside.maxX - w, max(inside.minX, x)),
                            y: min(inside.maxY - h, max(inside.minY, y)), width: w, height: h)
        return (screen, window)
    }
}

/// Reserve the same trailing space while a second title may still arrive.
final class WindowSearchLocationCell: NSTableCellView {
    let diagram = WindowSearchLocationView()

    override func layout() {
        diagram.isHidden = bounds.width < WindowSearchLocationLayout.minimumRowWidth
        super.layout()
    }

    func show(_ location: WindowSearchLocation?) {
        let label = location?.label
        diagram.location = location
        diagram.setAccessibilityElement(location != nil)
        diagram.setAccessibilityRole(.image)
        diagram.setAccessibilityLabel(label)
        setAccessibilityHelp(label)
        toolTip = [textField?.stringValue, label].compactMap { $0 }.joined(separator: "\n")
    }
}

final class WindowSearchLocationView: NSView {
    private typealias L = WindowSearchLocationLayout
    var location: WindowSearchLocation? {
        didSet { needsDisplay = true }
    }

    override var intrinsicContentSize: NSSize { L.size }

    override func draw(_ dirtyRect: NSRect) {
        guard let location else { return }
        let (screen, window) = location.outlines(in: bounds)
        let outline = NSBezierPath(roundedRect: screen, xRadius: L.radius, yRadius: L.radius)
        outline.lineWidth = L.stroke
        NSColor.secondaryLabelColor.setStroke()
        outline.stroke()
        NSColor.labelColor.setFill()
        NSBezierPath(roundedRect: window, xRadius: L.windowRadius, yRadius: L.windowRadius).fill()
    }
}
