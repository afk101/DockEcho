import Combine
import Foundation

/// Main-thread lifetime shared by delayed presentation, thumbnail delivery and enlargement.
/// No window discovery, screen capture or event handling is needed to invalidate a session.
final class PreviewWork {
    var pendingShow: DispatchWorkItem?
    var pendingChoice: Task<Void, Never>?
    var pendingCloseCheck: DispatchWorkItem?
    var pendingCapture: Task<Void, Never>?
    private(set) var zoomCapture: Task<Void, Never>?
    var zoomDeadline: TimeInterval?
    private var zoomBusy = false
    var clearPanel: (() -> Void)?
    private let privacy: PreviewPrivacy
    private var generation = 0
    private var zoomGeneration = 0
    private var invalidation: AnyCancellable?
    private var imageRule: AnyCancellable?

    init(privacy: PreviewPrivacy) {
        self.privacy = privacy
        invalidation = privacy.invalidated.merge(with: privacy.captureChanged).sink { [weak self] in self?.hideNow() }
    }

    deinit { cancelAll() }

    /// 从排队时起跟踪当前应用。改动别的应用不收起本面板；恢复常规也不能复用旧请求。
    func watchImages(for bundleID: String) {
        imageRule = privacy.$titleOnlyApps
            .map { $0?.contains(bundleID) }
            .removeDuplicates().dropFirst()
            .sink { [weak self] _ in self?.hideNow() }
    }

    func cancelShow() {
        pendingShow?.cancel()
        pendingShow = nil
    }

    /// A cancelled system capture can outlive its panel. Do not start even a new
    /// enlargement until it actually returns. Only the tracker can spend a deadline.
    func startZoomIfDue(at now: TimeInterval, _ start: () -> Task<Void, Never>?) {
        guard !zoomBusy, let deadline = zoomDeadline, now >= deadline else { return }
        zoomDeadline = nil
        zoomBusy = true
        let current = isCurrent(zoom: true)
        guard let task = start() else { zoomBusy = false; return }
        if current() { zoomCapture = task } else { task.cancel() }
        Task { @MainActor [weak self] in
            await task.value
            self?.zoomCapture = nil
            self?.zoomBusy = false
        }
    }

    /// Count from a successful delivery, not the start of discovery. Even a late
    /// screenshot is followed by a full interval; missed ticks are never replayed.
    func scheduleRefresh(_ rate: PreviewRefreshRate, after delivery: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        zoomDeadline = delivery + rate.interval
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
        imageRule = nil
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
