import AppKit
import Carbon.HIToolbox
import XCTest
@testable import DockEcho

extension FolderPreviewTests {
    @MainActor func untilFileState(_ description: String, _ condition: () -> Bool,
                                   file: StaticString = #filePath, line: UInt = #line) {
        let end = Date().addingTimeInterval(2)
        while !condition(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(condition(), description, file: file, line: line)
    }

    @MainActor private func fileController(folder: URL, render: @escaping FolderPreviewController.Render = FolderFilePage.render)
        throws -> (FolderPreviewController, FolderPreviewPanel, PreviewPrivacy, HoverTarget) {
        _ = NSApplication.shared
        let suite = "DockEcho.PreviewFile." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let anchor = NSRect(x: screen.frame.midX, y: screen.frame.minY, width: 40, height: 50)
        let target = HoverTarget(bundleID: folder.path, anchor: anchor, screen: screen, orientation: .bottom)
        let privacy = PreviewPrivacy(defaults: defaults)
        var panel: FolderPreviewPanel?
        let controller = FolderPreviewController(defaults: defaults, privacy: privacy, render: render,
            present: { panel = $0 }, perform: { _, _ in XCTFail("No external action during preview"); return false },
            mouseLocation: { NSPoint(x: anchor.midX, y: anchor.midY) })
        controller.preferences.enabled = true
        controller.preferences.previewFiles = true
        controller.preferences.delay = 0
        controller.preferences.sort = .name
        controller.hover(.folder(folder, target))
        untilFileState("real directory listed") { panel != nil }
        return (controller, try XCTUnwrap(panel), privacy, target)
    }

    @MainActor func testHoverAndKeyboardSelectionDoNotRenderBeforeSpaceOrWhileDisabled() throws {
        let folder = try makePreviewFolder()
        try sampleImage(folder.appendingPathComponent("A.png"), red: true)
        try sampleImage(folder.appendingPathComponent("B.png"), red: false)
        let unexpected = expectation(description: "no speculative rendering")
        unexpected.isInverted = true
        let (controller, panel, _, target) = try fileController(folder: folder) { _, _ in
            unexpected.fulfill()
            return nil
        }
        defer { controller.hideNow() }
        try focusFolderList(panel)
        try sendFileKey(panel, kVK_DownArrow)
        XCTAssertEqual(panel.content.table.selectedRow, 1)
        XCTAssertFalse(panel.content.isPreviewing)
        XCTAssertNotNil(panel.content.onPreview)
        wait(for: [unexpected], timeout: 0.1)
        controller.preferences.previewFiles = false
        controller.hover(.folder(folder, target))
        untilFileState("list still works without previews") { panel.content.table.numberOfRows == 2 }
        try focusFolderList(panel)
        XCTAssertNil(panel.content.onPreview)
        try sendFileKey(panel, kVK_Space, characters: " ")
        XCTAssertFalse(panel.content.isPreviewing)
        XCTAssertNil(panel.content.fileView.image.image)
    }

    @MainActor func testSpaceSwitchZoomPagingAndReturnKeepRealSelectionAndListPosition() throws {
        let root = try makePreviewFolder()
        for i in 0..<40 { try Data().write(to: root.appendingPathComponent("00 文件 \(i).txt")) }
        let a = root.appendingPathComponent("A 截图.png")
        let b = root.appendingPathComponent("B 截图.png")
        let pdf = root.appendingPathComponent("C 文档.pdf")
        try sampleImage(a, red: true)
        try sampleImage(b, red: false)
        try samplePDF(pdf)
        let (controller, panel, privacy, target) = try fileController(folder: root)
        defer { controller.hideNow() }
        let table = panel.content.table, preview = panel.content.fileView
        let frame = panel.frame
        XCTAssertFalse(panel.isVisible || table.ownsKeyboard || panel.content.isPreviewing)
        try focusFolderList(panel)
        try sendFileKey(panel, kVK_End)
        try sendFileKey(panel, kVK_UpArrow)
        try sendFileKey(panel, kVK_UpArrow)
        XCTAssertEqual(table.selectedRow, 40)
        let old = table.visibleRect
        XCTAssertGreaterThan(old.minY, 0)
        func check(_ url: URL, channel: KeyPath<NSColor, CGFloat>) throws {
            untilFileState("expected \(url.lastPathComponent)") { preview.title.stringValue == url.lastPathComponent }
            panel.content.layoutSubtreeIfNeeded()
            let rep = try XCTUnwrap(preview.image.bitmapImageRepForCachingDisplay(in: preview.image.bounds))
            preview.image.cacheDisplay(in: preview.image.bounds, to: rep)
            let color = try XCTUnwrap(rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2)?.usingColorSpace(.deviceRGB))
            XCTAssertGreaterThan(color[keyPath: channel], 0.9)
            XCTAssertTrue(table.ownsKeyboard)
        }
        try sendFileKey(panel, kVK_Space, characters: " ")
        try check(a, channel: \.redComponent)
        try sendFileKey(panel, kVK_ANSI_Equal)
        XCTAssertGreaterThan(preview.scroll.magnification, 1)
        let wheel = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -72, wheel2: 0, wheel3: 0))
        preview.scroll.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: wheel)))
        XCTAssertEqual(table.visibleRect, old)
        try sendFileKey(panel, kVK_DownArrow)
        XCTAssertNil(preview.image.image)
        XCTAssertTrue(preview.title.stringValue.isEmpty)
        try check(b, channel: \.blueComponent)
        XCTAssertEqual(preview.scroll.magnification, 1)
        try sendFileKey(panel, kVK_DownArrow)
        try check(pdf, channel: \.greenComponent)
        try sendFileKey(panel, kVK_RightArrow)
        try check(pdf, channel: \.blueComponent)
        try sendFileKey(panel, kVK_Escape)
        XCTAssertNil(preview.image.image)
        XCTAssertTrue(preview.isHidden && preview.title.stringValue.isEmpty)
        XCTAssertEqual(panel.frame, frame)
        XCTAssertEqual(table.visibleRect, old)
        XCTAssertTrue(table.ownsKeyboard)
        XCTAssertEqual(table.selectedRow, 42)
        try sendFileKey(panel, kVK_Space)
        try check(pdf, channel: \.greenComponent)
        try sendFileKey(panel, kVK_Space)
        XCTAssertTrue(preview.isHidden && table.ownsKeyboard)
        try sendFileKey(panel, kVK_Space)
        try check(pdf, channel: \.greenComponent)
        privacy.excludeDisplay(ScreenGeometry.displayKey(target.screen), true)
        XCTAssertNil(preview.image.image)
        XCTAssertTrue(table.items.isEmpty && preview.title.stringValue.isEmpty)
        XCTAssertNil(preview.title.toolTip)
    }

    @MainActor func testVisibleFileBecomesUnavailableOnReplacementAndSelectionChanges() throws {
        let folder = try makePreviewFolder()
        let file = folder.appendingPathComponent("a.png")
        try sampleImage(file, red: true)
        try Data("bad".utf8).write(to: folder.appendingPathComponent("b.png"))
        try Data("text".utf8).write(to: folder.appendingPathComponent("c.txt"))
        let (controller, panel, _, _) = try fileController(folder: folder)
        defer { controller.hideNow() }
        let preview = panel.content.fileView
        try focusFolderList(panel)
        try sendFileKey(panel, kVK_Space)
        untilFileState("first preview") { preview.image.image != nil }
        try Data("changed".utf8).write(to: file, options: .atomic)
        untilFileState("old picture and name removed") { preview.image.image == nil && preview.title.stringValue.isEmpty }
        try sendFileKey(panel, kVK_DownArrow)
        untilFileState("corrupt data") { preview.subviews.compactMap { $0 as? NSTextField }.contains { $0.stringValue == "无法读取此文件" } }
        try sendFileKey(panel, kVK_DownArrow)
        XCTAssertNil(preview.image.image)
        XCTAssertTrue(preview.title.stringValue.isEmpty)
        panel.content.table.deselectAll(nil)
        XCTAssertTrue(preview.isHidden)
    }
}

extension FolderPreviewTests {
    @MainActor func testBlockedDecoderCannotSurviveSelectionClosePauseSwitchOrDisable() throws {
        let source = try makePreviewFolder()
        let alternate = try makePreviewFolder()
        let a = source.appendingPathComponent("A.png"), b = source.appendingPathComponent("B.png")
        try sampleImage(a, red: true)
        try sampleImage(b, red: false)
        let other = alternate.appendingPathComponent("A.png")
        try sampleImage(other, red: false)
        for reason in ["selection", "space", "escape", "privacy", "presentation", "display", "folder", "app", "setting", "master", "copy", "focus"] {
            let entered = expectation(description: "requested A: \(reason)")
            let released = expectation(description: "A completed after invalidation")
            let gate = DispatchSemaphore(value: 0)
            let (controller, panel, privacy, target) = try fileController(folder: source) { file, page in
                XCTAssertFalse(Thread.isMainThread)
                let result = FolderFilePage.render(file, page: page)
                if file.url == a {
                    entered.fulfill()
                    XCTAssertEqual(gate.wait(timeout: .now() + 3), .success)
                    released.fulfill()
                } else {
                    XCTAssertEqual(file.url, b)
                    XCTAssertEqual(reason, "selection")
                }
                return result
            }
            defer { controller.hideNow() }
            let view = panel.content, preview = view.fileView
            XCTAssertFalse(view.isPreviewing)
            try focusFolderList(panel)
            try sendFileKey(panel, kVK_Space)
            wait(for: [entered], timeout: 2)
            switch reason {
            case "selection": try sendFileKey(panel, kVK_DownArrow)
            case "space": try sendFileKey(panel, kVK_Space)
            case "escape": try sendFileKey(panel, kVK_Escape)
            case "privacy": privacy.paused = true; privacy.paused = false
            case "presentation":
                privacy.presentationProtected = true
                XCTAssertTrue(view.table.items.isEmpty)
                privacy.presentationProtected = false
            case "display": privacy.excludeDisplay(ScreenGeometry.displayKey(target.screen), true)
            case "folder": controller.hover(.folder(alternate, target))
            case "app": controller.hover(.app(target))
            case "setting": controller.preferences.previewFiles = false
            case "master": controller.preferences.enabled = false
            case "copy": controller.hideNow()
            case "focus": view.table.keyWindow = { _ in false }
            default: XCTFail()
            }
            XCTAssertNil(preview.image.image)
            XCTAssertTrue(preview.title.stringValue.isEmpty)
            gate.signal()
            wait(for: [released], timeout: 2)
            if reason == "selection" {
                untilFileState("only the new row may render") { preview.title.stringValue == b.lastPathComponent }
            } else {
                if reason == "folder" { untilFileState("new list") { view.table.items == [other] } }
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
                XCTAssertTrue(preview.isHidden, reason)
                XCTAssertNil(preview.image.image)
                XCTAssertTrue(preview.title.stringValue.isEmpty)
                XCTAssertNil(preview.title.toolTip)
            }
        }
    }
}
