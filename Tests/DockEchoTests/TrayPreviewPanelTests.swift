import AppKit
import Carbon.HIToolbox
import XCTest
@testable import DockEcho

/// 日常回归只模拟窗口获得按键的状态，不向桌面发送事件。
private final class TrayPreviewTestPanel: FileTray {
    var focused = true
    override var isKeyWindow: Bool { focused }
    override func makeKeyAndOrderFront(_ sender: Any?) {}
}

extension FolderPreviewTests {
    @MainActor private func dropInTray(_ urls: [URL], panel: FileTray) throws {
        let drag = FileDrag()
        defer { drag.draggingPasteboard.releaseGlobally() }
        drag.draggingSourceOperationMask = .copy
        XCTAssertTrue(drag.draggingPasteboard.writeObjects(urls as [NSURL]))
        XCTAssertEqual(panel.tray.draggingEntered(drag), .copy)
        XCTAssertTrue(panel.tray.performDragOperation(drag))
        panel.tray.layoutSubtreeIfNeeded()
    }

    @MainActor private func trayKey(_ key: Int, in panel: FileTray, flags: NSEvent.ModifierFlags = [],
                                   repeated: Bool = false) throws {
        let characters = [kVK_Space: " ", kVK_Escape: "\u{1b}", kVK_UpArrow: "\u{f700}",
                          kVK_DownArrow: "\u{f701}", kVK_LeftArrow: "\u{f702}", kVK_RightArrow: "\u{f703}"]
        let text = try XCTUnwrap(characters[key])
        let modifiers: NSEvent.ModifierFlags = [kVK_Space, kVK_Escape].contains(key) ? flags : [.function, .numericPad]
        panel.sendEvent(try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
            timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: text,
            charactersIgnoringModifiers: text, isARepeat: repeated, keyCode: UInt16(key))))
    }

    @MainActor private func checkImage(_ page: TrayPreviewView, url: URL, color: KeyPath<NSColor, CGFloat>,
                                       capture: String? = nil) throws {
        let view = page.fileView
        untilFileState("等待 \(url.lastPathComponent)") { view.image.image != nil && view.title.toolTip == url.path }
        let image = try XCTUnwrap(view.image.image?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let pixel = try XCTUnwrap(NSBitmapImageRep(cgImage: image)
            .colorAt(x: image.width / 2, y: image.height / 2)?.usingColorSpace(.deviceRGB))
        XCTAssertGreaterThan(pixel[keyPath: color], 0.9)
        page.layoutSubtreeIfNeeded()
        XCTAssertEqual(view.title.stringValue, url.lastPathComponent)
        XCTAssertEqual(view.title.lineBreakMode, .byTruncatingMiddle)
        XCTAssertTrue(view.image.accessibilityLabel()?.contains(url.lastPathComponent) == true)
        for parent in [page, view] {
            for button in parent.subviews.compactMap({ $0 as? NSButton }) where !button.isHidden {
                XCTAssertTrue(parent.bounds.contains(button.frame))
                XCTAssertFalse(button.accessibilityLabel()?.isEmpty ?? true)
            }
        }
        if let capture { try FileTrayPanelTests.capture(try XCTUnwrap(page.superview), name: capture) }
    }

    @MainActor private func checkDragFromTray(_ tray: FileTrayView, selection: IndexSet,
                                            files: [URL], destination: URL) throws {
        let table = tray.table
        XCTAssertEqual(table.selectedRowIndexes, selection)
        XCTAssertTrue(table.canDragRows(with: selection, at: .zero))
        XCTAssertEqual(FileTrayConstants.exportOperation, .copy)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        XCTAssertTrue(board.writeObjects(try selection.map { try XCTUnwrap(tray.tableView(table, pasteboardWriterForRow: $0)) }))
        let received = try XCTUnwrap(FileDrop.urls(from: board))
        XCTAssertEqual(received.map(\.path), selection.map { files[$0].path })
        for (number, original) in received.enumerated() {
            let copy = destination.appendingPathComponent("\(number)-\(original.lastPathComponent)")
            try FileManager.default.copyItem(at: original, to: copy)
            XCTAssertEqual(try Data(contentsOf: copy), try Data(contentsOf: original))
        }
    }

    @MainActor func testTrayPreviewFromMenuThroughSameNamesPDFAndCopy() throws {
        _ = NSApplication.shared
        let f = try TrayCopyFixture()
        let dir = try f.folder("交付")
        try f.configure([dir])
        f.defaults.set(true, forKey: TrayPreviewDefaults.enabledKey)
        let red = try f.folder("春季发布会/初稿").appendingPathComponent("宣传图.png")
        let blue = try f.folder("春季发布会/定稿").appendingPathComponent(red.lastPathComponent)
        let pdf = try f.folder("春季发布会/印刷").appendingPathComponent("春季发布会 · 各渠道投放排期与宣传物料交付清单（印刷版）v12.pdf")
        try sampleImage(red, red: true)
        try sampleImage(blue, red: false)
        try samplePDF(pdf)
        let files = try (0..<8).map { try f.file("附录\($0).txt", in: "春季发布会/策划") }
            + [red, f.file("备注.txt", in: "春季发布会/文案"), blue, pdf]
        let rows: IndexSet = [8, 10, 11]
        let visible = ProcessInfo.processInfo.environment["DOCKECHO_TRAY_PREVIEW_DISPLAYS"] == "1"
        let panel = visible ? FileTray(store: FileTrayStore(), defaults: f.defaults)
            : TrayPreviewTestPanel(store: FileTrayStore(), defaults: f.defaults)
        let settings = DockEchoSettings.isolated(f.defaults)
        let center = NotificationCenter()
        let host = AppDelegate(settings: settings, notifications: center, permissionState: { (false, false) })
        settings.controller.panels.fileTray = panel
        defer {
            host.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
            panel.close()
        }
        let entry = try XCTUnwrap(host.startCommands().item(withTitle: FileTrayConstants.menuTitle))
        XCTAssertFalse(entry.isHidden)
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(entry.action), to: entry.target, from: entry))
        XCTAssertEqual(panel.isVisible, visible)
        XCTAssertTrue(panel.isKeyWindow)
        XCTAssertEqual(panel.animationBehavior, .none)
        let tray = panel.tray, table = tray.table
        XCTAssertTrue(panel.firstResponder === table)
        panel.appearance = NSAppearance(named: .aqua)
        try dropInTray(files, panel: panel)
        table.selectRowIndexes(rows, byExtendingSelection: false)
        table.scrollRowToVisible(11)
        let origin = table.visibleRect.origin
        XCTAssertGreaterThan(origin.y, 0)
        let start = try XCTUnwrap(Array(rows).firstIndex(of: table.selectedRow))
        try trayKey(kVK_Space, in: panel)
        let page = try XCTUnwrap(panel.contentView as? TrayPreviewView)
        XCTAssertTrue(panel.firstResponder === page)
        for _ in 0..<start { try trayKey(kVK_UpArrow, in: panel) }
        try checkImage(page, url: red, color: \.redComponent, capture: "b2-image-light")
        try trayKey(kVK_DownArrow, in: panel)
        try checkImage(page, url: blue, color: \.blueComponent, capture: "b2-same-name")
        try trayKey(kVK_DownArrow, in: panel)
        try checkImage(page, url: pdf, color: \.greenComponent, capture: "b2-pdf-light")
        try trayKey(kVK_RightArrow, in: panel)
        try checkImage(page, url: pdf, color: \.blueComponent)
        XCTAssertTrue(page.fileView.image.accessibilityLabel()?.contains("第 2 页") == true)
        try trayKey(kVK_LeftArrow, in: panel)
        try checkImage(page, url: pdf, color: \.greenComponent)
        try trayKey(kVK_Escape, in: panel)
        XCTAssertTrue(panel.contentView === tray && panel.firstResponder === table)
        XCTAssertEqual(table.selectedRow, Array(rows)[start])
        XCTAssertEqual(table.visibleRect.origin, origin)
        XCTAssertNil(page.fileView.image.image)
        try checkDragFromTray(tray, selection: rows, files: files, destination: dir)
        try FileTrayPanelTests.capture(try XCTUnwrap(tray.superview), name: "b2-returned")

        panel.setContentSize(FileTrayConstants.minimumSize)
        panel.appearance = NSAppearance(named: .darkAqua)
        tray.layoutSubtreeIfNeeded()
        table.scrollRowToVisible(10)
        let compactOrigin = table.visibleRect.origin
        try trayKey(kVK_Space, in: panel)
        let compact = try XCTUnwrap(panel.contentView as? TrayPreviewView)
        for _ in start..<2 { try trayKey(kVK_DownArrow, in: panel) }
        try checkImage(compact, url: pdf, color: \.greenComponent)
        try trayKey(kVK_RightArrow, in: panel)
        try checkImage(compact, url: pdf, color: \.blueComponent, capture: "b2-pdf-compact-dark")
        try trayKey(kVK_Space, in: panel)
        XCTAssertTrue(panel.firstResponder === table)
        XCTAssertEqual(table.selectedRowIndexes, rows)
        XCTAssertEqual(table.visibleRect.origin, compactOrigin)
        tray.copyButton.performClick(nil)
        let review = try XCTUnwrap(panel.contentView as? TrayCopyView)
        let confirm = try XCTUnwrap(LaunchGroupUI(window: panel).controls(NSButton.self).first { $0.title == "确认复制" })
        XCTAssertFalse(confirm.isEnabled)
        try trayKey(kVK_Space, in: panel)
        XCTAssertTrue(confirm.isEnabled)
        XCTAssertTrue(panel.contentView === review && panel.firstResponder === review.table)
        XCTAssertEqual(review.table.selectedRow, rows.count + 2)
        try trayKey(kVK_Escape, in: panel)
        XCTAssertTrue(panel.contentView === tray && panel.firstResponder === table)
        XCTAssertEqual(table.selectedRowIndexes, rows)
        if visible {
            for screen in NSScreen.screens {
                let id = ScreenGeometry.displayID(screen)
                center.post(name: .dockEchoOpenFileTrayRequested, object: nil, userInfo: [ShortcutConstants.displayIDKey: id])
                untilFileState("在目标屏打开暂存") { panel.isKeyWindow && panel.screen == screen }
                table.selectRowIndexes([8], byExtendingSelection: false)
                try trayKey(kVK_Space, in: panel)
                let current = try XCTUnwrap(panel.contentView as? TrayPreviewView)
                try checkImage(current, url: red, color: \.redComponent, capture: "b2-screen-\(id)")
                XCTAssertTrue(screen.visibleFrame.contains(panel.frame))
                let mode = try XCTUnwrap(CGDisplayCopyDisplayMode(id))
                print("B2 display=\(id) size=\(mode.pixelWidth)×\(mode.pixelHeight) mirror=\(CGDisplayIsInMirrorSet(id))"
                    + " key=\(panel.isKeyWindow) visible=\(panel.isVisible) frame=\(panel.frame)")
                try trayKey(kVK_Space, in: panel)
                XCTAssertEqual(table.selectedRowIndexes, [8])
            }
        }
        panel.hide()
        XCTAssertFalse(panel.isVisible)
    }

    @MainActor func testTrayPreviewRequiresFocusAndHonorsFullListAndSingleSelection() throws {
        _ = NSApplication.shared
        let f = try TrayCopyFixture()
        f.defaults.set(true, forKey: FileTrayConstants.enabledKey)
        let panel = TrayPreviewTestPanel(store: FileTrayStore(), defaults: f.defaults)
        defer { panel.close() }
        panel.show(on: nil)
        let first = try f.file("甲.png")
        let other = try f.file("笔记.txt", in: "春季发布会/文案")
        let last = try f.file("乙.png")
        try sampleImage(first, red: true)
        try sampleImage(last, red: false)
        try dropInTray([first, other, last], panel: panel)
        let table = panel.tray.table
        table.selectRowIndexes([0], byExtendingSelection: false)
        try trayKey(kVK_Space, in: panel)
        XCTAssertTrue(panel.contentView === panel.tray)
        f.defaults.set(true, forKey: TrayPreviewDefaults.enabledKey)
        table.deselectAll(nil)
        try trayKey(kVK_Space, in: panel)
        XCTAssertTrue(panel.contentView === panel.tray)
        table.selectRowIndexes([0], byExtendingSelection: false)
        panel.focused = false
        try trayKey(kVK_Space, in: panel)
        XCTAssertTrue(panel.contentView === panel.tray)
        panel.focused = true
        panel.makeFirstResponder(nil)
        try trayKey(kVK_Space, in: panel)
        XCTAssertTrue(panel.contentView === panel.tray)
        panel.makeFirstResponder(table)
        for flag in [NSEvent.ModifierFlags.command, .option, .control, .shift, .function] {
            try trayKey(kVK_Space, in: panel, flags: flag)
            XCTAssertTrue(panel.contentView === panel.tray)
        }
        try trayKey(kVK_Space, in: panel, repeated: true)
        XCTAssertTrue(panel.contentView === panel.tray)

        for single in [true, false] {
            f.defaults.set(single, forKey: TrayPreviewDefaults.selectionOnlyKey)
            let selection: IndexSet = single ? [0] : [0, 2]
            table.selectRowIndexes(selection, byExtendingSelection: false)
            let atEnd = table.selectedRow == 2
            try trayKey(kVK_Space, in: panel)
            let page = try XCTUnwrap(panel.contentView as? TrayPreviewView)
            if atEnd { try checkImage(page, url: last, color: \.blueComponent) }
            else { try checkImage(page, url: first, color: \.redComponent) }
            try trayKey(kVK_Space, in: panel, repeated: true)
            XCTAssertTrue(panel.contentView === page)
            try trayKey(atEnd ? kVK_UpArrow : kVK_DownArrow, in: panel)
            XCTAssertNil(page.fileView.image.image)
            XCTAssertEqual(page.fileView.title.toolTip, other.path)
            let ui = LaunchGroupUI(window: panel)
            XCTAssertTrue(ui.controls(NSTextField.self).contains { $0.stringValue == "仅支持本地图片和 PDF" })
            try FileTrayPanelTests.capture(try XCTUnwrap(page.superview), name: "b2-unsupported")
            let label = atEnd ? "上一个文件（↑）" : "下一个文件（↓）"
            let button = try XCTUnwrap(ui.controls(NSButton.self).first { $0.accessibilityLabel() == label })
            button.performClick(nil)
            if atEnd { try checkImage(page, url: first, color: \.redComponent) }
            else { try checkImage(page, url: last, color: \.blueComponent) }
            try trayKey(kVK_Space, in: panel)
            XCTAssertEqual(table.selectedRowIndexes, selection)
        }
    }

    @MainActor func testTrayPreviewForgetsReplacedVisibleFileAndNeverAdoptsSamePath() throws {
        _ = NSApplication.shared
        let f = try TrayCopyFixture()
        f.defaults.set(true, forKey: FileTrayConstants.enabledKey)
        f.defaults.set(true, forKey: TrayPreviewDefaults.enabledKey)
        let panel = TrayPreviewTestPanel(store: FileTrayStore(), defaults: f.defaults)
        defer { panel.close() }
        panel.show(on: nil)
        let file = try f.file("预览.png")
        try sampleImage(file, red: true)
        try dropInTray([file], panel: panel)
        let table = panel.tray.table
        table.selectRowIndexes([0], byExtendingSelection: false)
        try trayKey(kVK_Space, in: panel)
        let page = try XCTUnwrap(panel.contentView as? TrayPreviewView)
        try checkImage(page, url: file, color: \.redComponent)
        let replacement = try f.file("蓝色.png")
        try sampleImage(replacement, red: false)
        try Data(contentsOf: replacement).write(to: file, options: .atomic)
        untilFileState("移除已被换件的画面") { page.fileView.image.image == nil }
        XCTAssertNil(page.fileView.image.accessibilityLabel())
        try trayKey(kVK_Escape, in: panel)
        try trayKey(kVK_Space, in: panel)
        let reopened = try XCTUnwrap(panel.contentView as? TrayPreviewView)
        let ui = LaunchGroupUI(window: panel)
        untilFileState("重新进入不接管新文件") { ui.controls(NSTextField.self).contains { $0.stringValue.contains("文件不可用") } }
        XCTAssertNil(reopened.fileView.image.image)
        try trayKey(kVK_Space, in: panel)
        XCTAssertFalse(table.canDragRows(with: [0], at: .zero))
        try dropInTray([file], panel: panel)
        table.selectRowIndexes([0], byExtendingSelection: false)
        try trayKey(kVK_Space, in: panel)
        let accepted = try XCTUnwrap(panel.contentView as? TrayPreviewView)
        try checkImage(accepted, url: file, color: \.blueComponent)
        f.defaults.set(true, forKey: PreviewPrivacyKeys.presentation)
        XCTAssertNil(accepted.fileView.image.image)
        XCTAssertNil(accepted.fileView.title.toolTip)
        XCTAssertTrue(accepted.isHidden && panel.tray.isHidden)
        XCTAssertEqual(table.numberOfRows, 0)
    }

    @MainActor func testTrayPreviewCancelsLateFramesOnNavigationReplacementDismissalAndPrivacy() throws {
        _ = NSApplication.shared
        enum Interrupt: CaseIterable { case change, replace, replaceInStore, escape, hide, close, disable, protect }
        for action in Interrupt.allCases {
            let f = try TrayCopyFixture()
            let first = try f.file("图.png", in: "甲")
            let last = try f.file("图.png", in: "乙")
            try sampleImage(first, red: true)
            try sampleImage(last, red: false)
            let entered = expectation(description: "解码完成 \(action)")
            let finished = expectation(description: "迟到帧 \(action)")
            let hold = DispatchSemaphore(value: 0)
            let reader = TrayPreviewReader { file, number in
                let frame = FolderFilePage.render(file, page: number)
                if file.url == first {
                    XCTAssertNotNil(frame)
                    entered.fulfill()
                    XCTAssertEqual(hold.wait(timeout: .now() + 5), .success)
                    XCTAssertTrue(Task.isCancelled, "\(action)")
                    finished.fulfill()
                }
                return frame
            }
            f.defaults.set(true, forKey: FileTrayConstants.enabledKey)
            f.defaults.set(true, forKey: TrayPreviewDefaults.enabledKey)
            let panel = TrayPreviewTestPanel(store: FileTrayStore(), defaults: f.defaults, reader: reader)
            defer { panel.close() }
            panel.show(on: nil)
            try dropInTray([first, last], panel: panel)
            panel.tray.table.selectRowIndexes([0], byExtendingSelection: false)
            try trayKey(kVK_Space, in: panel)
            let preview = try XCTUnwrap(panel.contentView as? TrayPreviewView)
            wait(for: [entered], timeout: 2)
            switch action {
            case .change: try trayKey(kVK_DownArrow, in: panel)
            case .replace, .replaceInStore:
                try Data(contentsOf: last).write(to: first, options: .atomic)
                if action == .replaceInStore {
                    XCTAssertTrue(panel.tray.store.add([first]))
                } else {
                    let ui = LaunchGroupUI(window: panel)
                    untilFileState("解码时换件") {
                        ui.controls(NSTextField.self).contains { $0.stringValue.contains("文件已更改") }
                    }
                }
            case .escape: try trayKey(kVK_Escape, in: panel)
            case .hide: panel.hide()
            case .close: panel.close()
            case .disable: f.defaults.set(false, forKey: TrayPreviewDefaults.enabledKey)
            case .protect:
                f.defaults.set(true, forKey: PreviewPrivacyKeys.presentation)
                f.defaults.set(false, forKey: PreviewPrivacyKeys.presentation)
                XCTAssertTrue(panel.tray.isHidden)
            }
            hold.signal()
            wait(for: [finished], timeout: 2)
            LaunchGroupUI(window: panel).settle()
            if action == .change {
                try checkImage(preview, url: last, color: \.blueComponent)
            } else {
                XCTAssertNil(preview.fileView.image.image, "\(action)")
                if action != .replace {
                    XCTAssertTrue(preview.isHidden)
                    XCTAssertNil(preview.window)
                    XCTAssertNil(preview.fileView.title.toolTip)
                    XCTAssertTrue(preview.fileView.title.stringValue.isEmpty)
                }
            }
        }
    }
}
