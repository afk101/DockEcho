import Combine
import Foundation

/// Main-thread lifetime shared by delayed presentation, thumbnail delivery and enlargement.
/// No window discovery, screen capture or event handling is needed to invalidate a session.
final class PreviewWork {
    var pendingShow: DispatchWorkItem?
    var pendingChoice: Task<Void, Never>?
    var pendingCloseCheck: DispatchWorkItem?
    var pendingCapture: Task<Void, Never>?
    var zoomCapture: Task<Void, Never>?
    var zoomDeadline: TimeInterval?
    var clearPanel: (() -> Void)?
    private var generation = 0
    private var zoomGeneration = 0
    private var invalidation: AnyCancellable?

    init(privacy: PreviewPrivacy) {
        invalidation = privacy.invalidated.merge(with: privacy.captureChanged).sink { [weak self] in self?.hideNow() }
    }

    deinit { cancelAll() }

    func cancelShow() {
        pendingShow?.cancel()
        pendingShow = nil
    }

    func cancelZoom() {
        zoomGeneration &+= 1
        zoomDeadline = nil
        zoomCapture?.cancel()
        zoomCapture = nil
    }

    func cancelAll() {
        generation &+= 1   // late thumbnails are ignored
        cancelShow()
        pendingChoice?.cancel()
        pendingChoice = nil
        cancelZoom()
        pendingCapture?.cancel()
        pendingCapture = nil
        pendingCloseCheck?.cancel()
        pendingCloseCheck = nil
    }

    func hideNow() {
        cancelAll()
        clearPanel?()
    }

    /// Re-enabling previews must not revive a result from before the privacy change.
    func isCurrent(zoom: Bool = false) -> () -> Bool {
        let batch = generation, enlargement = zoomGeneration
        return { [weak self] in
            guard let self else { return false }
            return self.generation == batch && (!zoom || self.zoomGeneration == enlargement)
        }
    }
}
