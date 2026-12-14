import AppKit
import Combine
import CoreImage
import ScreenCaptureKit

struct DockCoverRegion: Equatable {
    let displayID: CGDirectDisplayID
    let dockPID: pid_t
    let displayKey: String
    let display: CGRect
    let frame: CGRect
    let captureFrame: CGRect
    let scale: CGFloat

    var capturePixelSize: CGSize {
        CGSize(width: captureFrame.width * scale, height: captureFrame.height * scale)
    }

    init?(dock: VisibleDock, display: CGRect, settings: DockSettings, scale: CGFloat, displayKey: String = "") {
        // Cover the bottom Dock while it is always visible.
        guard settings.orientation == .bottom, !settings.autohide, DockCoverConstants.supportedScales.contains(scale),
              !dock.frame.isEmpty, display.contains(dock.frame),
              display.maxY - dock.frame.maxY <= DockCoverConstants.edgeTolerance else { return nil }
        let band = CGRect(x: dock.frame.minX - DockCoverConstants.sidePadding,
                          y: dock.frame.minY - DockCoverConstants.topPadding,
                          width: dock.frame.width + 2 * DockCoverConstants.sidePadding,
                          height: display.maxY - dock.frame.minY + DockCoverConstants.topPadding)
            .integral.intersection(display)
        let heightLimit = floor(display.height * DockCoverConstants.maximumHeightFraction)
        guard !band.isEmpty, band.height <= heightLimit else { return nil }
        displayID = dock.displayID
        dockPID = dock.pid
        self.displayKey = displayKey
        self.display = display
        self.scale = scale
        frame = band
        let side = DockCoverConstants.handoffSideReserve
        let top = min(DockCoverConstants.handoffTopReserve, heightLimit - band.height)
        captureFrame = CGRect(x: band.minX - side, y: band.minY - top,
                              width: band.width + 2 * side, height: band.height + top)
            .intersection(display)
    }

    /// A reconnected display can have a new numeric ID. Never carry its old rectangle across the change.
    func sameSource(as other: DockCoverRegion) -> Bool {
        displayKey == other.displayKey && dockPID == other.dockPID && scale == other.scale
    }

    func safelyCovers(_ other: DockCoverRegion) -> Bool {
        sameSource(as: other) && displayID == other.displayID && display == other.display
            && captureFrame.contains(other.frame)
    }

    func canReuse(for other: DockCoverRegion) -> Bool {
        guard safelyCovers(other) else { return false }
        let slop = DockCoverConstants.geometrySlop
        return abs(frame.minX - other.frame.minX) <= slop && abs(frame.maxX - other.frame.maxX) <= slop
            && abs(frame.minY - other.frame.minY) <= slop
    }
}

struct DockCoverStatus: Equatable {
    let id: CGDirectDisplayID
    let key: String
    let status: CopyStatus

    init(_ region: DockCoverRegion, _ status: CopyStatus) {
        id = region.displayID
        key = region.displayKey
        self.status = status
    }
}

/// The slim backing takes input in the blank area so hidden native tiles cannot receive clicks.
/// The regular DockWindow is ordered above it and handles its own icons.
@MainActor
final class DockCover: NSPanel {
    typealias Stream = @MainActor (DockCoverRegion, @escaping @MainActor (CGImage) -> Void) async throws -> Void
    private let defaults: UserDefaults
    private let stream: Stream?
    private let reveal: @MainActor (NSPanel) -> Void
    var onVisibilityChange: (() -> Void)?
    private var requested: DockCoverRegion?
    private var presented: DockCoverRegion?
    private var capture: Task<Void, Never>?
    private var streamGeneration = 0
    private let hasAccess: () -> Bool
    private var currentRegion: (() -> DockCoverRegion?)?
    // Keep the original stop until a replacement proves itself with a complete frame.
    private var stopped: (region: DockCoverRegion, cause: DockCoverStop)?
    private var attempts = 0
    private var lastWake: TimeInterval?
    private var firstFrameAt: TimeInterval?
    private var recovery: Task<Void, Never>?
    @Published private var notice: DockCoverStatus?
    private var firstFrameDeadline: Task<Void, Never>?
    private let backdrop = NSView()
    private var status = "not requested"

    var coveredDisplay: CGDirectDisplayID? { isVisible ? presented?.displayID : nil }
    // 请求可能保留在失败的流上；只有首帧期限仍生效时才称为“正在等待”。
    var statusUpdates: AnyPublisher<DockCoverStatus?, Never> { $notice.eraseToAnyPublisher() }
    var diagnostics: String { "Same-display local backdrop: \(status)" }

    init(defaults: UserDefaults = .standard, stream: Stream? = nil, hasAccess: (() -> Bool)? = nil,
         reveal: @escaping @MainActor (NSPanel) -> Void = { $0.orderFrontRegardless() }) {
        self.defaults = defaults
        self.stream = stream
        self.hasAccess = hasAccess ?? (stream == nil ? CGPreflightScreenCaptureAccess : { true })
        self.reveal = reveal
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        backdrop.wantsLayer = true
        contentView = backdrop
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp,
             .rightMouseDragged, .otherMouseDown, .otherMouseUp, .otherMouseDragged, .scrollWheel:
            return
        default:
            super.sendEvent(event)
        }
    }

    // Stop and denial survive transient missing geometry. Only an explicit refresh or opt-out clears them.
    func reset() {
        stopped = nil
        attempts = 0
        update(nil)
    }

    func monitor(_ currentRegion: @escaping () -> DockCoverRegion?) {
        self.currentRegion = currentRegion
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            workspace.addObserver(self, selector: #selector(woke), name: name, object: nil)
        }
    }

    @objc private func woke() {
        guard !defaults.noScreenCapture, !defaults.presentationProtected else { return }
        if let region = requested, capture?.isCancelled == false {
            // The stop callback may be queued behind the wake. Never carry a wake across generations.
            let now = ProcessInfo.processInfo.systemUptime
            if let lastWake, now - lastWake < DockCoverConstants.wakeGrace { return }
            lastWake = now
            if !hasAccess() { halt(.noAccess, for: region) }
        } else if stopped?.cause.temporary == true, recovery == nil {
            // The screen list may still be settling. Remember the wake, never the old geometry.
            if stopped?.cause == .blank { stopped?.cause = .interrupted }
            if let current = currentRegion?() { update(current) }
        }
    }

    func update(_ candidate: DockCoverRegion?) {
        let region = defaults.noScreenCapture || defaults.presentationProtected ? nil : candidate
        if let presented, region.map(presented.safelyCovers) != true {
            hideBackdrop()
        }
        if let region, capture?.isCancelled == false, !hasAccess() {
            requested = region
            halt(.noAccess, for: region)
            return
        }
        if region == requested {
            if region != nil, capture == nil { scheduleRecovery() }
            return
        }
        if stopped == nil, let region, requested?.canReuse(for: region) == true { return }
        invalidate()
        requested = region
        notice = nil
        if region == nil { status = "not requested; showing the native Dock" }
        if capture == nil { reconcile() }
    }

    private func invalidate() {
        streamGeneration &+= 1
        lastWake = nil
        firstFrameAt = nil
        recovery?.cancel()
        recovery = nil
        cancelFirstFrameDeadline()
        capture?.cancel()
    }

    private func hideBackdrop() {
        guard presented != nil else { return }
        orderOut(nil)
        backdrop.layer?.contents = nil
        presented = nil
    }

    private func showNative(reason: String) {
        status = reason
        guard presented != nil else { return }
        hideBackdrop()
        onVisibilityChange?()
    }

    private func reconcile() {
        guard let region = requested else { return }
        guard stopped != nil else { startCapture(region); return }
        publishStop(for: region)
        scheduleRecovery()
    }

    private func publishStop(for region: DockCoverRegion) {
        guard let stopped, stopped.region.sameSource(as: region) else { return }
        let state: CopyStatus
        switch stopped.cause {
        case .interrupted, .blank:
            state = attempts < DockCoverConstants.recoveryDelays.count ? .interrupted : .retry
        case .userStopped: state = .stopped
        case .noAccess: state = .accessUnavailable
        case .unavailable, .timeout: state = .unknown
        }
        notice = DockCoverStatus(region, state)
    }

    private func halt(_ cause: DockCoverStop, for region: DockCoverRegion) {
        let now = ProcessInfo.processInfo.systemUptime
        let justWoke = lastWake.map { now - $0 <= DockCoverConstants.wakeGrace } == true
        if let firstFrameAt, now - firstFrameAt >= DockCoverConstants.stableInterval { attempts = 0 }
        // Do not turn an initial startup failure into an automatic capture loop.
        let verified = firstFrameAt != nil || stopped?.cause.temporary == true
        let reason: DockCoverStop = cause.temporary && !verified ? .unavailable : cause
        invalidate()
        stopped = (region, reason)
        showNative(reason: "\(reason); showing the native Dock")
        publishStop(for: region)
        if justWoke, reason.temporary { woke() }
    }

    private func scheduleRecovery() {
        guard capture == nil, recovery == nil, let region = requested, let stopped,
              stopped.region.sameSource(as: region), attempts < DockCoverConstants.recoveryDelays.count,
              stopped.cause == .interrupted else { return }
        guard hasAccess() else { halt(.noAccess, for: region); return }
        let generation = streamGeneration
        let delay = DockCoverConstants.recoveryDelays[attempts]
        recovery = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: delay) } catch { return }
            guard !Task.isCancelled, let self, generation == self.streamGeneration else { return }
            self.recovery = nil
            self.resume(region)
        }
    }

    func retry(_ region: DockCoverRegion) {
        guard notice?.status == .retry else { return }
        resume(region)
    }

    private func resume(_ region: DockCoverRegion) {
        guard capture == nil, let stopped, stopped.cause.temporary, stopped.region.sameSource(as: region),
              requested == region, currentRegion?() == region else { return }
        if attempts < DockCoverConstants.recoveryDelays.count { attempts += 1 }
        startCapture(region)
    }

    private func startCapture(_ region: DockCoverRegion) {
        // Never enter ScreenCaptureKit or request a new permission when access is not already granted.
        guard hasAccess() else { halt(.noAccess, for: region); return }
        status = "waiting for the bounded backdrop"
        // A new stream can use exactly the old rectangle after a privacy pause.
        let generation = streamGeneration
        startFirstFrameDeadline(generation)
        notice = DockCoverStatus(region, .waiting)
        let valid: @MainActor () -> Bool = { [weak self] in
            self?.isCurrent(region, generation: generation) == true
        }
        let send: @MainActor (CGImage) -> Void = { [weak self] image in
            self?.present(image, for: region, generation: generation)
        }
        capture = Task { [weak self, stream, defaults] in
            var reason = DockCoverStop.unavailable
            do {
                if !Task.isCancelled, valid() {
                    if self?.hasAccess() != true { throw DockCoverStop.noAccess }
                    if let stream {
                        try await stream(region, send)
                    } else {
                        try await DockCoverCapture.run(region, defaults: defaults, valid: valid, present: send) {
                            guard let self, self.streamGeneration == generation else { return }
                            self.showNative(reason: "stream ending; showing the native Dock")
                        }
                    }
                }
            } catch { reason = DockCoverStop(error) }
            self?.captureEnded(generation, region: region, cause: reason)
        }
    }

    private func startFirstFrameDeadline(_ generation: Int) {
        firstFrameDeadline = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: DockCoverConstants.firstFrameTimeoutNanoseconds) } catch { return }
            guard !Task.isCancelled, let self, generation == self.streamGeneration,
                  let region = self.requested else { return }
            self.halt(.timeout, for: region)
        }
    }

    private func cancelFirstFrameDeadline() {
        // 后续帧不再发布首帧状态。
        guard let deadline = firstFrameDeadline else { return }
        deadline.cancel()
        firstFrameDeadline = nil
    }

    private func captureEnded(_ generation: Int, region: DockCoverRegion, cause: DockCoverStop) {
        capture = nil
        guard generation == streamGeneration else {
            // Keep the old safe image while changing regions, but never overlap streams.
            // An explicit opt-out during teardown also vetoes a queued replacement.
            if cause == .userStopped || cause == .noAccess {
                stopped = (region, cause)
                showNative(reason: "\(cause); showing the native Dock")
            }
            reconcile()
            return
        }
        halt(cause, for: region)
    }

    private func isCurrent(_ region: DockCoverRegion, generation: Int) -> Bool {
        guard streamGeneration == generation, !defaults.noScreenCapture, !defaults.presentationProtected,
              let current = currentRegion?() else { return false }
        return stopped == nil ? region.canReuse(for: current) : region == current
    }

    private func present(_ image: CGImage, for region: DockCoverRegion, generation: Int) {
        guard streamGeneration == generation, !Task.isCancelled, !defaults.noScreenCapture,
              !defaults.presentationProtected, region == requested,
              image.width == Int(region.capturePixelSize.width), image.height == Int(region.capturePixelSize.height)
        else { return }
        if firstFrameDeadline != nil {
            guard isCurrent(region, generation: generation) else { halt(.unavailable, for: region); return }
            guard hasAccess() else { halt(.noAccess, for: region); return }
            cancelFirstFrameDeadline()
            firstFrameAt = ProcessInfo.processInfo.systemUptime
            lastWake = nil
            stopped = nil
            notice = nil
            status = "capturing \(image.width)×\(image.height) px at up to \(DockCoverConstants.framesPerSecond) fps"
        }
        let needsOrdering = !isVisible
        let frame = region.captureFrame
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if presented != region {
            setFrame(ScreenGeometry.cocoa(fromQuartz: frame), display: false)
            backdrop.layer?.contentsScale = region.scale
        }
        backdrop.layer?.contents = image
        CATransaction.commit()
        presented = region
        if needsOrdering {
            reveal(self)
            onVisibilityChange?()
        }
    }
}

/// A frame marked "stopped" has no reason. Only a matching delegate error can identify
/// an interrupted connection. System stops, invalid sources and other domains are not evidence.
enum DockCoverStop: Error {
    case interrupted, blank, userStopped, noAccess, unavailable, timeout

    var temporary: Bool { self == .interrupted || self == .blank }

    init(_ error: Error) {
        if let reason = error as? Self { self = reason; return }
        let ns = error as NSError
        guard ns.domain == SCStreamErrorDomain else { self = .unavailable; return }
        switch SCStreamError.Code(rawValue: ns.code) {
        case .failedApplicationConnectionInterrupted: self = .interrupted
        case .userStopped: self = .userStopped
        case .userDeclined, .missingEntitlements: self = .noAccess
        default: self = .unavailable
        }
    }
}

/// Output and delegate callbacks use different queues. Retire the buffered image as soon
/// as either reports a stop; keep the explicit reason until stopCapture has completed.
final class DockCoverFrames {
    let (images, sink) = AsyncStream<CGImage>.makeStream(bufferingPolicy: .bufferingNewest(1))
    private let lock = NSLock()
    private var terminal: DockCoverStop?
    private var delegateStop: DockCoverStop?

    var reason: DockCoverStop? { lock.withLock { delegateStop ?? terminal } }

    func finish(_ error: Error? = nil) {
        lock.withLock {
            if let error {
                let cause = DockCoverStop(error)
                if delegateStop == nil || cause == .userStopped || cause == .noAccess { delegateStop = cause }
            }
            // stopCapture can itself emit a final .stopped sample after a blank display.
            if terminal == nil { terminal = .unavailable }
        }
        sink.finish()
    }

    func receive(_ status: SCFrameStatus, image: () -> CGImage?) {
        switch status {
        case .complete:
            if reason == nil, let raster = image() { sink.yield(raster) }
        case .blank:
            lock.withLock { if terminal == nil { terminal = .blank } }
            sink.finish()
        case .suspended, .stopped: finish()
        case .idle, .started: break
        @unknown default: finish()
        }
    }
}

/// The stream samples only the configured band, never audio. At most one delivered frame waits
/// to be composited; no frame or screenshot is written or transmitted by the app.
private final class DockCoverCapture: NSObject, SCStreamOutput, SCStreamDelegate {
    private let defaults: UserDefaults
    private let frames = DockCoverFrames()
    private let context = CIContext(options: [.cacheIntermediates: false])

    private init(defaults: UserDefaults) { self.defaults = defaults }

    static func run(_ region: DockCoverRegion, defaults: UserDefaults,
                    valid: @MainActor () -> Bool, present: @MainActor (CGImage) -> Void,
                    ending: @MainActor () -> Void) async throws {
        try Task.checkCancellation()
        guard !defaults.noScreenCapture, !defaults.presentationProtected else { return }
        guard CGPreflightScreenCaptureAccess() else { throw DockCoverStop.noAccess }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        try Task.checkCancellation()
        let frame = region.captureFrame
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let excluded = content.applications.filter { $0.processID == region.dockPID || $0.processID == ownPID }
        guard let display = content.displays.first(where: { $0.displayID == region.displayID }),
              display.frame == region.display, display.frame.contains(frame),
              excluded.contains(where: {
                  $0.processID == region.dockPID && $0.bundleIdentifier == ShelfOverlapConstants.dockBundleID
              }), excluded.contains(where: { $0.processID == ownPID }) else { return }
        // Keep the true wallpaper, which macOS can render in a desktop-level window owned by Dock.
        // Exclude both live processes, not just their current foreground windows (e.g. a new preview).
        let desktopLevel = Int(CGWindowLevelForKey(.desktopWindow))
        let wallpaper = content.windows.filter {
            $0.owningApplication?.processID == region.dockPID && $0.windowLayer <= desktopLevel
                && $0.frame.intersects(display.frame)
        }
        let filter = SCContentFilter(display: display, excludingApplications: excluded, exceptingWindows: wallpaper)
        if #available(macOS 14.0, *), CGFloat(filter.pointPixelScale) != region.scale { return }
        if #available(macOS 14.2, *) { filter.includeMenuBar = false }
        let config = SCStreamConfiguration()
        config.sourceRect = frame.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
        config.width = Int(region.capturePixelSize.width)
        config.height = Int(region.capturePixelSize.height)
        config.minimumFrameInterval = CMTime(value: 1, timescale: DockCoverConstants.framesPerSecond)
        config.queueDepth = DockCoverConstants.queueDepth
        config.showsCursor = false
        if #available(macOS 13.0, *) { config.capturesAudio = false }
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.colorSpaceName = CGColorSpace.sRGB

        let consumer = DockCoverCapture(defaults: defaults)
        guard await valid(), !Task.isCancelled, !defaults.noScreenCapture else { return }
        guard CGPreflightScreenCaptureAccess() else { throw DockCoverStop.noAccess }
        let stream = SCStream(filter: filter, configuration: config, delegate: consumer)
        try stream.addStreamOutput(consumer, type: .screen, sampleHandlerQueue: DispatchQueue(label: "dockecho.local-dock-cover"))
        try Task.checkCancellation()
        guard !defaults.noScreenCapture, !defaults.presentationProtected else { return }
        do { try await stream.startCapture() }
        catch {
            consumer.frames.finish(error)
            throw consumer.frames.reason ?? DockCoverStop.unavailable
        }
        for await image in consumer.frames.images {
            guard !Task.isCancelled, image.width == config.width, image.height == config.height else { break }
            await MainActor.run {
                if consumer.frames.reason == nil { present(image) }
            }
        }
        await ending()
        do { try await stream.stopCapture() }
        catch {
            let cause = DockCoverStop(error)
            if cause == .userStopped || cause == .noAccess { throw cause }
            // A blank frame alone does not prove that the old stream finished stopping.
            if consumer.frames.reason == .blank { throw DockCoverStop.unavailable }
        }
        if let reason = consumer.frames.reason { throw reason }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        frames.finish(error)
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of outputType: SCStreamOutputType) {
        guard !defaults.noScreenCapture, !defaults.presentationProtected else { frames.finish(); return }
        guard outputType == .screen,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let raw = attachments.first?[.status] as? Int,
              let status = SCFrameStatus(rawValue: raw) else { return }
        frames.receive(status) {
            guard sample.isValid, CMSampleBufferDataIsReady(sample), let buffer = sample.imageBuffer else { return nil }
            let image = CIImage(cvPixelBuffer: buffer)
            return context.createCGImage(image, from: image.extent, format: .RGBA8,
                                         colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        }
    }
}
