import AppKit
import XCTest
@testable import DockEcho

final class PreviewPanelTests: XCTestCase {
    @MainActor func testHidingDropsTilesEvenBeforePanelAppears() throws {
        _ = NSApplication.shared
        let existing = NSApp.windows
        let controller = PreviewController()
        let view = try XCTUnwrap(NSApp.windows.compactMap { $0 as? PreviewPanel }
            .first { !existing.contains($0) }?.content)
        let window = WindowInfo(element: AXUIElementCreateApplication(getpid()), windowID: 0,
                                pid: getpid(), title: "样例", isMinimized: true)
        _ = view.show(appName: "测试", groups: [PreviewGroup(label: "本屏", windows: [window])],
                      placeholder: NSImage(), available: NSSize(width: 300, height: 220), mode: .automatic, size: .medium)
        XCTAssertFalse(view.isEmpty)
        controller.hideNow()
        XCTAssertTrue(view.isEmpty)
        XCTAssertNil(Thumbnailer.capture([0], owner: getpid(), maxPoints: 200, allowed: { _ in true }) {
            _, _ in XCTFail("missing id")
        })
    }

    @MainActor func testConstrainedPanelScrollsAllTheWayAndResetsOnSwitch() throws {
        _ = NSApplication.shared
        let panel = PreviewPanel()
        XCTAssertFalse(panel.canBecomeKey || panel.canBecomeMain)
        let view = panel.content
        let available = NSSize(width: 300, height: 220)
        let windows = (1...50).map {
            WindowInfo(element: AXUIElementCreateApplication(getpid()), windowID: 0, pid: getpid(),
                       title: String(repeating: "超长标题", count: 20) + " #\($0)", isMinimized: true)
        }
        for mode in PreviewMode.allCases {
            let size = view.show(appName: "测试", groups: [PreviewGroup(label: "其他屏 2", windows: windows)],
                                 placeholder: NSImage(), available: available, mode: mode, size: .large)
            panel.setFrame(NSRect(origin: .zero, size: size), display: false)
            view.layoutSubtreeIfNeeded()
            XCTAssertLessThanOrEqual(size.height, available.height)
            XCTAssertEqual(view.isList, mode != .thumbnails)
            let scroll = try XCTUnwrap(view.subviews.compactMap { $0 as? NSScrollView }.first)
            let doc = try XCTUnwrap(scroll.documentView)
            let tiles = doc.subviews.compactMap { $0 as? PreviewTileView }
            XCTAssertEqual(tiles.count, 50)
            XCTAssertEqual(scroll.documentVisibleRect.minY, 0)
            let last = try XCTUnwrap(tiles.last)
            XCTAssertFalse(scroll.documentVisibleRect.intersects(last.frame))
            XCTAssertTrue(last.scrollToVisible(last.bounds))
            XCTAssertTrue(scroll.documentVisibleRect.contains(last.frame), "\(scroll.documentVisibleRect) \(last.frame)")
            XCTAssertTrue(last.toolTip?.contains("#50\n其他屏 2 · 已最小化") == true)
            let image = try XCTUnwrap(last.subviews.compactMap { $0 as? NSImageView }.first)
            XCTAssertNotNil(image.image)
            XCTAssertTrue(last.visibleRect.contains(NSPoint(x: last.bounds.midX, y: last.bounds.midY)))
        }
    }

    @MainActor func testCaptionAndCountKeepDynamicColorAcrossAppearances() throws {
        _ = NSApplication.shared
        let panel = PreviewPanel()
        let target = WindowInfo(element: AXUIElementCreateApplication(-1), windowID: 0, pid: -1,
                                title: "样例", isMinimized: false)
        let view = panel.content
        let size = view.show(appName: "测试", groups: [PreviewGroup(label: "其他屏 2", windows: [target])],
                             placeholder: NSImage(), available: NSSize(width: 320, height: 310), mode: .list, size: .small)
        panel.setFrame(NSRect(origin: .zero, size: size), display: false)
        func labels(_ node: NSView) -> [NSTextField] {
            if let field = node as? NSTextField { return [field] }
            return node.subviews.flatMap(labels)
        }
        let secondary = labels(view).filter { $0.stringValue == "其他屏 2" || $0.stringValue == "1 个窗口" }
        XCTAssertEqual(secondary.count, 2)
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            panel.appearance = NSAppearance(named: appearance)
            for label in secondary {
                label.effectiveAppearance.performAsCurrentDrawingAppearance {
                    let white = label.textColor?.usingColorSpace(.genericGray)?.whiteComponent
                    XCTAssertEqual(white.map { $0 > 0.5 }, appearance == .darkAqua)
                }
            }
        }
    }

    func testMaterialMaskHasTransparentCornersAndFixedCapInsets() throws {
        _ = NSApplication.shared
        let view = PreviewPanel().content
        let radius = try XCTUnwrap(view.layer).cornerRadius
        let mask = try XCTUnwrap(view.maskImage)
        let insets = mask.capInsets
        XCTAssertEqual([insets.top, insets.left, insets.bottom, insets.right],
                       Array(repeating: radius, count: 4))
        XCTAssertEqual(mask.resizingMode, .stretch)

        let pixels = try XCTUnwrap(mask.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0) })
        let right = pixels.pixelsWide - 1, top = pixels.pixelsHigh - 1
        for x in [0, right] {
            for y in [0, top] {
                XCTAssertEqual(try XCTUnwrap(pixels.colorAt(x: x, y: y)).alphaComponent, 0)
            }
        }
        for (x, y) in [(right / 2, 0), (0, top / 2), (right / 2, top / 2)] {
            XCTAssertEqual(try XCTUnwrap(pixels.colorAt(x: x, y: y)).alphaComponent, 1)
        }
    }
}
