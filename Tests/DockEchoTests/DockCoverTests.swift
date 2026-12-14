import AppKit
import XCTest
@testable import DockEcho

func coverImage(_ size: CGSize) throws -> CGImage {
    try XCTUnwrap(CGContext(data: nil, width: Int(size.width), height: Int(size.height),
        bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
}

final class DockCoverTests: XCTestCase {
    private let display = CGRect(x: 1728, y: 0, width: 1920, height: 1080)

    @MainActor func testMirrorStopsSyntheticStreamAndRejectsOldFramesOnTheSameRegion() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let dock = SampleDock(id: ScreenGeometry.displayID(screen))
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var mirrored = false
        let privacy = PreviewPrivacy(defaults: defaults) { checking in
            [PreviewPrivacyDisplay(id: ScreenGeometry.displayKey(screen), name: "样本", frame: screen.frame,
                                   mirrored: checking && mirrored)]
        }
        var frames = [@MainActor (CGImage) -> Void]()
        var size = CGSize.zero
        var stops = 0, reveals = 0
        let cover = DockCover(defaults: defaults, stream: { region, send in
            size = region.capturePixelSize
            frames.append(send)
            defer { if Task.isCancelled { stops += 1 } }
            try await Task.sleep(nanoseconds: 5_000_000_000)
        }, reveal: { _ in reveals += 1 })
        let host = DockController(realDock: dock, defaults: defaults, cover: cover, privacy: privacy) { _ in }
        defer { host.copiesHidden = true }
        let layer = try XCTUnwrap(cover.contentView?.layer)
        func drain() { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        privacy.hideMirrors = true
        host.includePrimaryScreen = true
        drain()
        let first = try XCTUnwrap(frames.first)
        let image = try coverImage(size)
        first(image)
        XCTAssertNotNil(layer.contents)
        XCTAssertEqual(reveals, 1)
        privacy.excludeApp("example.app", true)
        XCTAssertNotNil(layer.contents)
        mirrored = true
        privacy.invalidated.send()
        XCTAssertNil(layer.contents)
        first(image)
        XCTAssertNil(layer.contents)
        drain()
        XCTAssertEqual(stops, 1)
        XCTAssertEqual(frames.count, 1)
        mirrored = false
        privacy.invalidated.send()
        drain()
        XCTAssertEqual(frames.count, 2)
        first(image)
        XCTAssertNil(layer.contents, "An old stream must not repaint after resuming the same region")
        XCTAssertEqual(reveals, 1)
        try XCTUnwrap(frames.last)(image)
        XCTAssertNotNil(layer.contents)
        privacy.paused = true
        XCTAssertNil(layer.contents)
        drain()
        XCTAssertEqual(stops, 2)
        privacy.presentationProtected = true
        privacy.paused = false
        host.dockBoundsChanged()
        drain()
        XCTAssertEqual(frames.count, 2)
        privacy.presentationProtected = false
        drain()
        let beforePresentation = try XCTUnwrap(frames.last)
        beforePresentation(image)
        XCTAssertNotNil(layer.contents)
        privacy.presentationProtected = true
        XCTAssertNil(layer.contents)
        beforePresentation(image)
        XCTAssertNil(layer.contents)
        drain()
        XCTAssertEqual(stops, 3)
        XCTAssertEqual(frames.count, 3)
        privacy.presentationProtected = false
        drain()
        XCTAssertEqual(frames.count, 4)
        beforePresentation(image)
        XCTAssertNil(layer.contents)
        XCTAssertEqual(reveals, 3)
        XCTAssertFalse(cover.isVisible)
    }

    @MainActor func testNoCaptureCancelsBackdropAndReacquiresOnlyOnFreshFrames() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let dock = SampleDock(id: ScreenGeometry.displayID(screen))
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let privacy = PreviewPrivacy(defaults: f.defaults)
        var frames = [@MainActor (CGImage) -> Void]()
        var size = CGSize.zero
        var stops = 0
        let cover = DockCover(defaults: f.defaults, stream: { region, send in
            size = region.capturePixelSize
            frames.append(send)
            defer { if Task.isCancelled { stops += 1 } }
            try await Task.sleep(nanoseconds: 5_000_000_000)
        }, reveal: { _ in })
        let host = DockController(realDock: dock, defaults: f.defaults, cover: cover, privacy: privacy) { _ in }
        host.connectedScreens = { [screen] }
        host.buildItems = { _, _, _, _ in [DockPreviewSample.front] }
        defer { host.copiesHidden = true }
        let layer = try XCTUnwrap(cover.contentView?.layer)
        func drain() { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        host.includePrimaryScreen = true
        drain()
        let first = try XCTUnwrap(frames.first)
        let image = try coverImage(size)
        first(image)
        XCTAssertNotNil(layer.contents)
        privacy.noScreenCapture = true
        XCTAssertNil(layer.contents)
        host.includePrimaryScreen = false
        host.includePrimaryScreen = true
        privacy.presentationProtected = true
        privacy.presentationProtected = false
        host.dockBoundsChanged()
        drain()
        XCTAssertEqual(stops, 1)
        XCTAssertEqual(frames.count, 1)
        XCTAssertTrue(host.includePrimaryScreen)
        privacy.noScreenCapture = false
        drain()
        XCTAssertEqual(frames.count, 2)
        first(image)
        XCTAssertNil(layer.contents)
        try XCTUnwrap(frames.last)(image)
        XCTAssertNotNil(layer.contents)
    }

    func testBandTracksNativeWidthWithoutChangingItsBottomEdge() throws {
        let usual = VisibleDock(displayID: 2, pid: 12, frame: CGRect(x: 1929, y: 1002, width: 1518, height: 67))
        let wider = VisibleDock(displayID: 2, pid: 12, frame: CGRect(x: 1903, y: 1002, width: 1570, height: 67))
        let settings = DockSettings()
        let normal = try XCTUnwrap(DockCoverRegion(dock: usual, display: display, settings: settings, scale: 1))
        let afterMinimizing = try XCTUnwrap(DockCoverRegion(dock: wider, display: display, settings: settings, scale: 1))
        XCTAssertEqual(normal.frame, CGRect(x: 1909, y: 994, width: 1558, height: 86))
        XCTAssertEqual(afterMinimizing.frame, CGRect(x: 1883, y: 994, width: 1610, height: 86))
        XCTAssertEqual(afterMinimizing.displayID, usual.displayID)
        XCTAssertEqual(afterMinimizing.dockPID, usual.pid)
        XCTAssertFalse(normal.canReuse(for: afterMinimizing), "Start a handoff for a real width change")
        XCTAssertTrue(normal.safelyCovers(afterMinimizing), "Keep the old cover until the replacement is ready")
        XCTAssertTrue(afterMinimizing.safelyCovers(normal), "Keep covering while the original range is restored")
    }

    func testSmallHoverChangesKeepTheSampleBand() throws {
        let usual = VisibleDock(displayID: 2, pid: 12, frame: CGRect(x: 2085, y: 1002, width: 1206, height: 68))
        let hover = VisibleDock(displayID: 2, pid: 12, frame: CGRect(x: 2084, y: 1002, width: 1209, height: 68))
        let settings = DockSettings()
        let normal = try XCTUnwrap(DockCoverRegion(dock: usual, display: display, settings: settings, scale: 1))
        let moved = try XCTUnwrap(DockCoverRegion(dock: hover, display: display, settings: settings, scale: 1))
        XCTAssertNotEqual(normal.frame, moved.frame)
        XCTAssertTrue(normal.canReuse(for: moved))
        XCTAssertTrue(moved.canReuse(for: normal))
    }

    func testOnlyPreservesBackdropWhileItsBandAndSourceStillCoverTheDock() throws {
        let frame = CGRect(x: 2085, y: 1002, width: 1206, height: 68)
        let inputs = [
            VisibleDock(displayID: 2, pid: 12, frame: frame),
            VisibleDock(displayID: 2, pid: 12, frame: frame.insetBy(dx: -33, dy: 0)),
            VisibleDock(displayID: 2, pid: 13, frame: frame),
            VisibleDock(displayID: 3, pid: 12, frame: frame),
        ]
        let regions = try inputs.map {
            try XCTUnwrap(DockCoverRegion(dock: $0, display: display, settings: DockSettings(), scale: 1))
        }
        for incompatible in regions.dropFirst() {
            XCTAssertFalse(regions[0].safelyCovers(incompatible))
            XCTAssertFalse(regions[0].canReuse(for: incompatible))
        }
        let changedDisplay = display.insetBy(dx: -10, dy: 0)
        let moved = try XCTUnwrap(DockCoverRegion(dock: inputs[0], display: changedDisplay,
                                                 settings: DockSettings(), scale: 1))
        XCTAssertFalse(regions[0].safelyCovers(moved))
    }

    func testBandClipsOnlyPaddingAndRejectsUntestedOrUnsafeBounds() throws {
        var settings = DockSettings()
        let edge = VisibleDock(displayID: 2, pid: 12, frame: CGRect(x: 1734, y: 1010, width: 1700, height: 65))
        let clipped = try XCTUnwrap(DockCoverRegion(dock: edge, display: display, settings: settings, scale: 1))
        XCTAssertEqual(clipped.frame.minX, display.minX)
        XCTAssertEqual(clipped.frame.maxY, display.maxY)
        XCTAssertEqual(clipped.captureFrame.minX, display.minX)
        XCTAssertEqual(clipped.captureFrame.maxY, display.maxY)
        XCTAssertTrue(clipped.captureFrame.contains(clipped.frame))
        XCTAssertNil(DockCoverRegion(dock: edge, display: display, settings: settings, scale: 3))

        let misplaced = VisibleDock(displayID: 2, pid: 12, frame: edge.frame.offsetBy(dx: 0, dy: -100))
        let oversize = VisibleDock(displayID: 2, pid: 12, frame: CGRect(x: 1734, y: 800, width: 1700, height: 275))
        let acrossDisplay = VisibleDock(displayID: 2, pid: 12, frame: edge.frame.offsetBy(dx: -20, dy: 0))
        for dock in [misplaced, oversize, acrossDisplay] {
            XCTAssertNil(DockCoverRegion(dock: dock, display: display, settings: settings, scale: 1))
        }
        settings.autohide = true
        XCTAssertNil(DockCoverRegion(dock: edge, display: display, settings: settings, scale: 1))
        settings.autohide = false
        settings.orientation = .left
        XCTAssertNil(DockCoverRegion(dock: edge, display: display, settings: settings, scale: 1))
    }

    func testRetinaCoverKeepsPointGeometryAndDoublesCapturePixels() throws {
        let dock = VisibleDock(displayID: 2, pid: 12, frame: CGRect(x: 2085, y: 1002, width: 1206, height: 68))
        let settings = DockSettings()
        let standard = try XCTUnwrap(DockCoverRegion(dock: dock, display: display, settings: settings, scale: 1))
        let retina = try XCTUnwrap(DockCoverRegion(dock: dock, display: display, settings: settings, scale: 2))

        XCTAssertEqual(retina.frame, standard.frame)
        XCTAssertEqual(retina.captureFrame, standard.captureFrame)
        XCTAssertEqual(standard.capturePixelSize, standard.captureFrame.size)
        XCTAssertEqual(retina.capturePixelSize,
                       CGSize(width: standard.captureFrame.width * 2, height: standard.captureFrame.height * 2))
        XCTAssertFalse(standard.canReuse(for: retina))
    }

    func testOnlyTrialCentersTilesAtRest() throws {
        _ = NSApplication.shared
        let url = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
        let finder = DockItem(id: DockModel.appID(for: url), url: url, name: "Finder", isRunning: false, kind: .app)
        let view = IconsView(frame: CGRect(x: 0, y: 0, width: 300, height: 100))
        var settings = DockSettings()
        settings.tileSize = 48
        func midpoint(centerTiles: Bool) throws -> CGFloat {
            view.configure(items: [finder], settings: settings, centerTiles: centerTiles)
            let icon = try XCTUnwrap(view.layer?.sublayers?.first { $0.contents != nil })
            return icon.frame.midX
        }
        XCTAssertEqual(try midpoint(centerTiles: false), 139.92, accuracy: 0.01)
        XCTAssertEqual(try midpoint(centerTiles: true), 150, accuracy: 0.01)
    }
}
