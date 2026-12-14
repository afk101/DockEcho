import AppKit
import Combine
import CoreImage
import ScreenCaptureKit

struct DockCoverRegion: Equatable {
    let displayID: CGDirectDisplayID
    let dockPID: pid_t
    let display: CGRect
    let frame: CGRect
    let captureFrame: CGRect
    let scale: CGFloat

    var capturePixelSize: CGSize {
        CGSize(width: captureFrame.width * scale, height: captureFrame.height * scale)
    }

    init?(dock: VisibleDock, display: CGRect, settings: DockSettings, scale: CGFloat) {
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
        self.display = display
        self.scale = scale
        frame = band
        let side = DockCoverConstants.handoffSideReserve
        let top = min(DockCoverConstants.handoffTopReserve, heightLimit - band.height)
        captureFrame = CGRect(x: band.minX - side, y: band.minY - top,
                              width: band.width + 2 * side, height: band.height + top)
            .intersection(display)
    }

    func safelyCovers(_ other: DockCoverRegion) -> Bool {
        displayID == other.displayID && dockPID == other.dockPID && display == other.display
            && scale == other.scale && captureFrame.contains(other.frame)
    }

    func canReuse(for other: DockCoverRegion) -> Bool {
        guard safelyCovers(other) else { return false }
        let slop = DockCoverConstants.geometrySlop
        return abs(frame.minX - other.frame.minX) <= slop && abs(frame.maxX - other.frame.maxX) <= slop
            && abs(frame.minY - other.frame.minY) <= slop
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
    @Published private var firstFrameDeadline: Task<Void, Never>?
    private let backdrop = NSView()
    private var status = "not requested"

    var coveredDisplay: CGDirectDisplayID? { isVisible ? presented?.displayID : nil }
    // 请求可能保留在失败的流上；只有首帧期限仍生效时才称为“正在等待”。
    var waitingDisplay: AnyPublisher<CGDirectDisplayID?, Never> {
        $firstFrameDeadline.map { [weak self] task in task == nil ? nil : self?.requested?.displayID }
            .eraseToAnyPublisher()
    }
    var diagnostics: String { "Same-display local backdrop: \(status)" }

    init(defaults: UserDefaults = .standard, stream: Stream? = nil,
         reveal: @escaping @MainActor (NSPanel) -> Void = { $0.orderFrontRegardless() }) {
        self.defaults = defaults
        self.stream = stream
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

    func update(_ candidate: DockCoverRegion?) {
        let region = defaults.noScreenCapture ? nil : candidate
        if let presented, region.map(presented.safelyCovers) != true {
            hideBackdrop()
        }
        if let region, requested?.canReuse(for: region) == true { return }
        guard region != requested else { return }
        requested = region
        streamGeneration &+= 1
        if region == nil { status = "not requested; showing the native Dock" }
        cancelFirstFrameDeadline()
        if region != nil { startFirstFrameDeadline() }
        if let capture { capture.cancel() } else { startCapture() }
    }

    private func hideBackdrop() {
        guard presented != nil else { return }
        orderOut(nil)
        backdrop.layer?.contents = nil
        presented = nil
    }

    private func showNative(reason: String) {
        status = reason
        let wasVisible = isVisible
        hideBackdrop()
        if wasVisible { onVisibilityChange?() }
    }

    private func startCapture() {
        guard let region = requested else { status = "not requested or unsupported geometry"; return }
        // Never enter ScreenCaptureKit or request a new permission when access is not already granted.
        guard stream != nil || CGPreflightScreenCaptureAccess() else {
            cancelFirstFrameDeadline()
            showNative(reason: "no existing Screen Recording access; showing the native Dock")
            return
        }
        status = "waiting for the bounded backdrop"
        let run: Stream = stream ?? { [defaults] region, frame in
            try await DockCoverCapture.run(region, defaults: defaults, present: frame)
        }
        // A new stream can use exactly the old rectangle after a privacy pause.
        let generation = streamGeneration
        capture = Task { [weak self] in
            if !Task.isCancelled, self?.defaults.noScreenCapture == false {
                try? await run(region) { [weak self] image in
                    guard let self, self.streamGeneration == generation else { return }
                    self.present(image, for: region)
                }
            }
            self?.captureEnded(cancelled: Task.isCancelled)
        }
    }

    private func startFirstFrameDeadline() {
        firstFrameDeadline = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: DockCoverConstants.firstFrameTimeoutNanoseconds) } catch { return }
            guard !Task.isCancelled else { return }
            self?.firstFrameTimedOut()
        }
    }

    private func cancelFirstFrameDeadline() {
        // 后续帧不再发布首帧状态。
        guard let deadline = firstFrameDeadline else { return }
        deadline.cancel()
        firstFrameDeadline = nil
    }

    private func firstFrameTimedOut() {
        requested = nil
        firstFrameDeadline = nil
        capture?.cancel()
        showNative(reason: "no complete backdrop arrived in time; showing the native Dock")
    }

    private func captureEnded(cancelled: Bool) {
        capture = nil
        streamGeneration &+= 1
        if cancelled {
            // Keep the old safe image while changing regions, but never overlap streams.
            if requested != nil { startCapture() }
        } else {
            cancelFirstFrameDeadline()
            showNative(reason: "capture unavailable; showing the native Dock")
        }
    }

    private func present(_ image: CGImage, for region: DockCoverRegion) {
        guard !Task.isCancelled, !defaults.noScreenCapture, region == requested else { return }
        cancelFirstFrameDeadline()
        let needsOrdering = !isVisible
        let frame = region.captureFrame
        if presented != region {
            status = "capturing \(image.width)×\(image.height) px at up to \(DockCoverConstants.framesPerSecond) fps"
        }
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

/// The stream samples only the configured band, never audio. At most one delivered frame waits
/// to be composited; no frame or screenshot is written or transmitted by the app.
private final class DockCoverCapture: NSObject, SCStreamOutput, SCStreamDelegate {
    private let defaults: UserDefaults
    private let frames: AsyncStream<CGImage>.Continuation
    private let context = CIContext(options: [.cacheIntermediates: false])

    private init(frames: AsyncStream<CGImage>.Continuation, defaults: UserDefaults) {
        self.defaults = defaults
        self.frames = frames
    }

    static func run(_ region: DockCoverRegion, defaults: UserDefaults,
                    present: @MainActor (CGImage) -> Void) async throws {
        try Task.checkCancellation()
        guard !defaults.noScreenCapture, CGPreflightScreenCaptureAccess() else { return }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        try Task.checkCancellation()
        let frame = region.captureFrame
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let excluded = content.applications.filter { $0.processID == region.dockPID || $0.processID == ownPID }
        guard let display = content.displays.first(where: { $0.displayID == region.displayID }),
              display.frame.contains(frame),
              excluded.contains(where: { $0.processID == region.dockPID }),
              excluded.contains(where: { $0.processID == ownPID }),
              CGPreflightScreenCaptureAccess() else { return }
        // Keep the true wallpaper, which macOS can render in a desktop-level window owned by Dock.
        // Exclude both live processes, not just their current foreground windows (e.g. a new preview).
        let desktopLevel = Int(CGWindowLevelForKey(.desktopWindow))
        let wallpaper = content.windows.filter {
            $0.owningApplication?.processID == region.dockPID && $0.windowLayer <= desktopLevel
                && $0.frame.intersects(display.frame)
        }
        let filter = SCContentFilter(display: display, excludingApplications: excluded, exceptingWindows: wallpaper)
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

        let (frames, output) = AsyncStream<CGImage>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let consumer = DockCoverCapture(frames: output, defaults: defaults)
        guard !Task.isCancelled, !defaults.noScreenCapture else { return }
        let stream = SCStream(filter: filter, configuration: config, delegate: consumer)
        try stream.addStreamOutput(consumer, type: .screen, sampleHandlerQueue: DispatchQueue(label: "dockecho.local-dock-cover"))
        try Task.checkCancellation()
        guard !defaults.noScreenCapture else { return }
        try await stream.startCapture()
        for await image in frames {
            guard !Task.isCancelled else { break }
            guard image.width == config.width, image.height == config.height else { break }
            await present(image)
        }
        try? await stream.stopCapture()
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        frames.finish()
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of outputType: SCStreamOutputType) {
        guard !defaults.noScreenCapture else { frames.finish(); return }
        guard outputType == .screen,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let raw = attachments.first?[.status] as? Int,
              let status = SCFrameStatus(rawValue: raw) else { return }
        if status == .blank || status == .suspended || status == .stopped {
            frames.finish()
            return
        }
        guard status == .complete, let buffer = sample.imageBuffer else { return }
        let image = CIImage(cvPixelBuffer: buffer)
        if let raster = context.createCGImage(image, from: image.extent, format: .RGBA8,
                                             colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) {
            frames.yield(raster)
        }
    }
}
