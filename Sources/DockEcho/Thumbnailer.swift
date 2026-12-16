import AppKit
import ScreenCaptureKit

/// Window thumbnails. Needs the Screen Recording permission.
enum Thumbnailer {
    /// One attempt per launch is made even when CGPreflightScreenCaptureAccess says no,
    /// because it can be wrong (see Permissions).
    private static var triedWithoutPermission = false

    /// Captures each window and reports the images on the main thread.
    /// `maxPoints` bounds the larger side; images are made at up to 2x for sharpness.
    static func capture(_ ids: [CGWindowID], owner: pid_t, maxPoints: CGFloat, zoom: Bool = false,
                        defaults: UserDefaults = .standard,
                        allowed: @escaping (CGWindowID) -> Bool,
                        onImage: @escaping (CGWindowID, CGImage) -> Void) -> Task<Void, Never>? {
        let ids = ids.filter { $0 != 0 }
        guard let first = ids.first, !defaults.noScreenCapture else { return nil }

        if #available(macOS 14.0, *) {
            if !Permissions.screenRecording(in: defaults) {
                guard !triedWithoutPermission else { return nil }
                triedWithoutPermission = true
            }
            return Task { @MainActor in
                guard !Task.isCancelled, !defaults.noScreenCapture, allowed(first),
                      let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
                else { return }
                for id in ids {
                    guard !Task.isCancelled else { return }
                    guard let window = content.windows.first(where: { $0.windowID == id }),
                          window.owningApplication?.processID == owner else { continue }
                    guard allowed(id), !Task.isCancelled, !defaults.noScreenCapture else { return }
                    guard let image = await screenshot(window, maxPoints: maxPoints, zoom: zoom) else { continue }
                    guard !Task.isCancelled, !defaults.noScreenCapture else { return }
                    Permissions.screenCaptureWorked = true
                    onImage(id, image)
                }
            }
        } else {
            guard Permissions.screenRecording(in: defaults) else { return nil }
            return Task.detached(priority: .userInitiated) {
                for id in ids {
                    // 旧系统只有窗口号可用于取图，先核对该号仍属于原进程。
                    guard let rows = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]],
                          rows.first?[kCGWindowOwnerPID as String] as? pid_t == owner else { continue }
                    guard await MainActor.run(body: { !Task.isCancelled && allowed(id) }),
                          !Task.isCancelled, !defaults.noScreenCapture else { return }
                    guard let image = legacyCapture(id) else { continue }
                    guard !defaults.noScreenCapture else { return }
                    await MainActor.run { if !Task.isCancelled { onImage(id, image) } }
                }
            }
        }
    }

    /// Refreshes have no speculative permission attempt, legacy fallback or retry.
    /// Discovery can suspend long enough for the pointer, owner or privacy rules to change.
    @available(macOS 14.0, *)
    @MainActor static func refresh(_ target: MoveTarget, allowed: @MainActor () async -> Bool) async -> CGImage? {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true),
              let window = content.windows.first(where: { $0.windowID == target.windowID }),
              window.owningApplication?.processID == target.pid, window.isOnScreen, window.isActive,
              await allowed() else { return nil }
        return await screenshot(window, maxPoints: PreviewZoomConstants.maxSide, zoom: true)
    }

    @available(macOS 14.0, *)
    @MainActor private static func screenshot(_ window: SCWindow, maxPoints: CGFloat, zoom: Bool) async -> CGImage? {
        let size = window.frame.size
        let scale = min(2, 2 * maxPoints / max(size.width, size.height, 1))
        let config = SCStreamConfiguration()
        config.width = max(1, Int(size.width * scale))
        config.height = max(1, Int(size.height * scale))
        config.showsCursor = false
        // A small 1× window otherwise occupies only one corner of the 2× canvas.
        // Fit the first and refreshed enlargements alike, without changing tiles.
        if zoom { config.scalesToFit = true }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        return try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    // MARK: macOS 12.3 – 13

    private typealias CreateImage = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?

    /// CGWindowListCreateImage cannot be called from code built with the macOS 15 SDK, but it
    /// still exists at run time on macOS 12–13, where ScreenCaptureKit cannot take screenshots.
    private static let createImage: CreateImage? = {
        guard let handle = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY),
              let symbol = dlsym(handle, "CGWindowListCreateImage") else { return nil }
        return unsafeBitCast(symbol, to: CreateImage.self)
    }()

    private static func legacyCapture(_ id: CGWindowID) -> CGImage? {
        let includingWindow: UInt32 = 1 << 3          // kCGWindowListOptionIncludingWindow
        let options: UInt32 = (1 << 0) | (1 << 4)     // boundsIgnoreFraming | nominalResolution
        return createImage?(.null, includingWindow, id, options)?.takeRetainedValue()
    }
}
