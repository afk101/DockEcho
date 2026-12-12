import AppKit

/// Normal windows on this desktop, across displays. No AX calls, window titles or image capture.
/// One WindowServer snapshot for every copy. Frames and displays are both in Quartz points.
struct DockWindowCounts: Equatable {
    private(set) var all: [String: Int] = [:]
    private(set) var local: [String: [String: Int]] = [:]
    private(set) var unplaced = Set<String>()
    fileprivate(set) var overlapping = Set<CGDirectDisplayID>()

    static func read(owners: [pid_t: String], displays: [MoveDisplay] = [],
                     installations: [pid_t: String] = [:], shelves: [CGDirectDisplayID: CGRect] = [:]) -> Self? {
        guard !owners.isEmpty,
              let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                   kCGNullWindowID) as? [[String: Any]],
              !rows.isEmpty else { return nil }
        return counts(in: rows, owners: owners, displays: displays, installations: installations, shelves: shelves)
    }

    static func counts(in rows: [[String: Any]], owners: [pid_t: String], displays: [MoveDisplay] = [],
                       installations: [pid_t: String] = [:], shelves: [CGDirectDisplayID: CGRect] = [:]) -> Self {
        let minimum = WindowCountConstants.minimumSize
        var counts = Self()
        // A known empty screen and a display absent from this sample are different.
        // Ambiguous identity: still supply global counts but do not filter either copy.
        let displays = Set(displays.map(\.key)).count == displays.count ? displays : []
        for display in displays { counts.local[display.key] = [:] }
        for row in rows {
            guard let pid = (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  let id = owners[pid], (row[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  (row[kCGWindowIsOnscreen as String] as? Bool) != false,
                  let alpha = row[kCGWindowAlpha as String] as? NSNumber, alpha.doubleValue > 0 else { continue }
            guard let bounds = row[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  rect.origin.x.isFinite, rect.origin.y.isFinite, rect.size.width.isFinite, rect.size.height.isFinite
            else { counts.unplaced.insert(id); continue }
            guard rect.size.width >= minimum.width, rect.size.height >= minimum.height else { continue }
            // Unlike a count, an intersection belongs to every shelf touched, not just the
            // largest display. Keep only the verdict, not the window's frame or identity.
            if !shelves.isEmpty, pid != getpid(), id != ShelfOverlapConstants.dockBundleID,
               (row[kCGWindowIsOnscreen as String] as? Bool) == true {
                for (display, shelf) in shelves where !shelf.intersection(rect).isEmpty {
                    counts.overlapping.insert(display)
                }
            }
            counts.all[id, default: 0] += 1
            // The same sample serves system tiles (bundle ID) and exact custom pins (install path).
            if let path = installations[pid], path != id { counts.all[path, default: 0] += 1 }
            guard !displays.isEmpty else { continue }
            guard let frame = owner(of: rect, in: displays) else { counts.unplaced.insert(id); continue }
            // Mirrored outputs share one logical desktop. Never count a window twice in the total.
            for display in displays where display.frame == frame {
                counts.local[display.key, default: [:]][id, default: 0] += 1
                if let path = installations[pid], path != id { counts.local[display.key, default: [:]][path, default: 0] += 1 }
            }
        }
        return counts
    }

    /// Positive overlap only. Break exact ties by stable display key, not current NSScreen order.
    private static func owner(of rect: CGRect, in displays: [MoveDisplay]) -> CGRect? {
        var best: MoveDisplay?
        var area: CGFloat = 0
        for display in displays {
            let part = rect.intersection(display.frame)
            guard !part.isEmpty else { continue }
            let overlap = part.width * part.height
            if overlap > area || (overlap == area && display.key < (best?.key ?? "")) {
                best = display
                area = overlap
            }
        }
        return best?.frame
    }
}

/// Keep one in-memory aggregate, not a history. A single bad read cannot empty the shelf.
/// Two failures fall back to mirroring; two successful observations of zero allow minimization.
struct DockWindowSample {
    private enum Gap { case failure, empty }
    private var pending: Gap?
    private(set) var latest: DockWindowCounts?

    mutating func receive(_ result: DockWindowCounts?) -> Bool {
        // Visibility consumes every fresh observation separately, even if the counts are identical.
        var counts = result
        counts?.overlapping = []
        guard counts != latest else { pending = nil; return false }
        if counts?.all.isEmpty != false {
            let gap: Gap = counts == nil ? .failure : .empty
            guard let previous = pending else { pending = gap; return false }
            // A failure and an empty result together cannot confirm zero. Fail open
            // instead of keeping stale numbers forever when the two alternate.
            latest = previous == gap ? counts : nil
        } else {
            latest = counts
        }
        pending = nil
        return true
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
