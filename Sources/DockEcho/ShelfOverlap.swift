import Foundation

/// Two agreeing observations, spaced apart even if preferences caused a burst of refreshes.
/// Missing samples fail open. A hung read cannot keep a shelf hidden past the last good sample.
struct ShelfOverlap {
    private(set) var confirmed = false
    private var pendingSince: Date?
    private var lastRead: Date?

    mutating func receive(_ hit: Bool?, started: Date, now: Date) {
        expire(at: now)
        guard let hit, Self.fresh(started, at: now) else { self = Self(); return }
        lastRead = started
        guard hit != confirmed else { pendingSince = nil; return }
        guard let pendingSince else { pendingSince = started; return }
        if started.timeIntervalSince(pendingSince) >= ShelfOverlapConstants.minimumConfirmation {
            confirmed = hit
            self.pendingSince = nil
        }
    }

    mutating func expire(at now: Date) {
        if let lastRead, !Self.fresh(lastRead, at: now) { self = Self() }
    }

    private static func fresh(_ start: Date, at now: Date) -> Bool {
        (0..<ShelfOverlapConstants.sampleLifetime).contains(now.timeIntervalSince(start))
    }
}
