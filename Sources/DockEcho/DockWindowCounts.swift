import AppKit

/// Normal windows on this desktop, across displays. No AX calls, window titles or image capture.
enum DockWindowCounts {
    static func read(owners: [pid_t: String]) -> [String: Int] {
        guard !owners.isEmpty,
              let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                   kCGNullWindowID) as? [[String: Any]] else { return [:] }
        return counts(in: rows, owners: owners)
    }

    static func counts(in rows: [[String: Any]], owners: [pid_t: String]) -> [String: Int] {
        let minimum = WindowCountConstants.minimumSize
        var counts: [String: Int] = [:]
        for row in rows {
            guard let pid = (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  let id = owners[pid], (row[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  let alpha = row[kCGWindowAlpha as String] as? NSNumber, alpha.doubleValue > 0,
                  let bounds = row[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  rect.width >= minimum.width, rect.height >= minimum.height else { continue }
            counts[id, default: 0] += 1
        }
        return counts
    }
}

/// Lower-left, on a separate layer. Even a full-width notification stays in the top 40%.
enum WindowCountBadge {
    static func image(count: Int, pixels: CGFloat) -> CGImage? {
        guard count > 0, pixels > 0 else { return nil }
        let size = NSSize(width: pixels, height: pixels)
        let limit = WindowCountConstants.largestCount
        let label = count > limit ? "\(limit)+" : String(count)
        let image = NSImage(size: size, flipped: false) { rect in
            let h = rect.height * WindowCountConstants.heightFraction
            let font = NSFont.monospacedDigitSystemFont(ofSize: h * WindowCountConstants.fontFraction, weight: .bold)
            let text = NSAttributedString(string: label, attributes: [.font: font, .foregroundColor: NSColor.white])
            let width = min(rect.width, max(h, text.size().width + h * DockBadgeConstants.horizontalPaddingFraction * 2))
            let ring = h * WindowCountConstants.ringFraction
            let pill = NSRect(x: 0, y: 0, width: width, height: h)
            NSColor.white.setFill()
            NSBezierPath(roundedRect: pill, xRadius: h / 2, yRadius: h / 2).fill()
            NSColor(white: WindowCountConstants.pillWhite, alpha: 1).setFill()
            NSBezierPath(roundedRect: pill.insetBy(dx: ring, dy: ring),
                         xRadius: h / 2 - ring, yRadius: h / 2 - ring).fill()
            text.draw(at: NSPoint(x: pill.midX - text.size().width / 2, y: pill.midY - text.size().height / 2))
            return true
        }
        var frame = NSRect(origin: .zero, size: size)
        return image.cgImage(forProposedRect: &frame, context: nil, hints: nil)
    }
}
