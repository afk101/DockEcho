import AppKit
import CoreImage
import ScreenCaptureKit

struct DockCoverRegion: Equatable {
    let displayID: CGDirectDisplayID
    let dockPID: pid_t
    let frame: CGRect

    init?(dock: VisibleDock, display: CGRect, settings: DockSettings, scale: CGFloat) {
        // The trial is limited to the bottom, non-auto-hiding 1× configuration tested in person.
        guard settings.orientation == .bottom, !settings.autohide, scale == 1,
              !dock.frame.isEmpty, display.contains(dock.frame),
              display.maxY - dock.frame.maxY <= DockCoverConstants.edgeTolerance else { return nil }
        let band = CGRect(x: dock.frame.minX - DockCoverConstants.sidePadding,
                          y: dock.frame.minY - DockCoverConstants.topPadding,
                          width: dock.frame.width + 2 * DockCoverConstants.sidePadding,
                          height: display.maxY - dock.frame.minY + DockCoverConstants.topPadding)
            .integral.intersection(display)
        guard !band.isEmpty, band.height <= display.height * DockCoverConstants.maximumHeightFraction else { return nil }
        displayID = dock.displayID
        dockPID = dock.pid
        frame = band
    }
}

/// The slim backing takes input in the blank area so hidden native tiles cannot receive clicks.
/// The regular DockWindow is ordered above it and handles its own icons.
@MainActor
final class DockCover: NSPanel {
    var onVisibilityChange: (() -> Void)?
    private var requested: DockCoverRegion?
    private var capture: Task<Void, Never>?
    private let backdrop = NSView()
    private var status = "not requested"

    var coveredDisplay: CGDirectDisplayID? { isVisible ? requested?.displayID : nil }
    var diagnostics: String { "Same-display local backdrop: \(status)" }

    init() {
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

    func update(_ region: DockCoverRegion?) {
        guard region != requested else { return }
        requested = region
        hideBackdrop()
        if let capture { capture.cancel() } else { startCapture() }
    }

    private func hideBackdrop() {
        orderOut(nil)
        backdrop.layer?.contents = nil
    }

    private func startCapture() {
        guard let region = requested else { status = "not requested or unsupported geometry"; return }
        // Never enter ScreenCaptureKit or request a new permission when access is not already granted.
        guard CGPreflightScreenCaptureAccess() else { status = "no existing Screen Recording access"; return }
        status = "waiting for the bounded backdrop"
        capture = Task { [weak self] in
            try? await DockCoverCapture.run(region) { [weak self] image in
                self?.present(image, for: region)
            }
            self?.captureEnded(cancelled: Task.isCancelled)
        }
    }

    private func captureEnded(cancelled: Bool) {
        capture = nil
        if cancelled {
            // Do not overlap streams; finish stopping the old region before starting another.
            startCapture()
        } else {
            status = "capture unavailable; showing the native Dock"
            let wasVisible = isVisible
            hideBackdrop()
            if wasVisible { onVisibilityChange?() }
        }
    }

    private func present(_ image: CGImage, for region: DockCoverRegion) {
        guard !Task.isCancelled, region == requested else { return }
        let needsOrdering = !isVisible
        if needsOrdering { setFrame(ScreenGeometry.cocoa(fromQuartz: region.frame), display: false) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backdrop.layer?.contents = image
        CATransaction.commit()
        if needsOrdering {
            status = "capturing \(Int(region.frame.width))×\(Int(region.frame.height)) pt at up to \(DockCoverConstants.framesPerSecond) fps"
            orderFrontRegardless()
            onVisibilityChange?()
        }
    }
}

/// The stream samples only the configured band, never audio. At most one delivered frame waits
/// to be composited; no frame or screenshot is written or transmitted by the app.
private final class DockCoverCapture: NSObject, SCStreamOutput, SCStreamDelegate {
    private let frames: AsyncStream<CGImage>.Continuation
    private let context = CIContext(options: [.cacheIntermediates: false])

    private init(frames: AsyncStream<CGImage>.Continuation) {
        self.frames = frames
    }

    static func run(_ region: DockCoverRegion, present: @MainActor (CGImage) -> Void) async throws {
        guard CGPreflightScreenCaptureAccess() else { return }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        try Task.checkCancellation()
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let excluded = content.applications.filter { $0.processID == region.dockPID || $0.processID == ownPID }
        guard let display = content.displays.first(where: { $0.displayID == region.displayID }),
              display.frame.contains(region.frame),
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
        config.sourceRect = region.frame.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
        config.width = Int(region.frame.width)
        config.height = Int(region.frame.height)
        config.minimumFrameInterval = CMTime(value: 1, timescale: DockCoverConstants.framesPerSecond)
        config.queueDepth = DockCoverConstants.queueDepth
        config.showsCursor = false
        if #available(macOS 13.0, *) { config.capturesAudio = false }
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.colorSpaceName = CGColorSpace.sRGB

        let (frames, output) = AsyncStream<CGImage>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let consumer = DockCoverCapture(frames: output)
        let stream = SCStream(filter: filter, configuration: config, delegate: consumer)
        try stream.addStreamOutput(consumer, type: .screen, sampleHandlerQueue: DispatchQueue(label: "dockecho.local-dock-cover"))
        try Task.checkCancellation()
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
