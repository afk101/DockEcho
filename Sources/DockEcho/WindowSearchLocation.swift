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
