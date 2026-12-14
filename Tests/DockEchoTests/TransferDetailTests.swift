import AppKit
import XCTest
@testable import DockEcho

@MainActor
final class TransferDetailTests: XCTestCase {
    private func render(_ ui: LaunchGroupUI, _ name: String, compact: Bool) throws {
        let window = ui.window
        window.appearance = NSAppearance(named: compact ? .darkAqua : .aqua)
        let size = compact ? SettingsWindowLayout.minimumSize : SettingsWindowLayout.size
        window.setContentSize(size)
        ui.settle()
        let content = try XCTUnwrap(window.contentView)
        XCTAssertEqual(content.bounds.size, size)
        if name == "entry" {
            let button = try XCTUnwrap(ui.controls(NSButton.self).first { $0.title == "导入预览…" })
            button.scrollToVisible(button.bounds.insetBy(dx: 0, dy: -SettingsWindowLayout.margin))
            ui.settle()
            XCTAssertTrue(content.bounds.contains(button.convert(button.bounds, to: content)))
        }
        if name == "conflict" {
            let list = try XCTUnwrap(ui.controls(NSScrollView.self).first {
                $0.bounds.width > SettingsWindowLayout.sidebarWidth &&
                ($0.documentView?.bounds.height ?? 0) > $0.bounds.height
            })
            let page = try XCTUnwrap(list.documentView)
            let y = page.isFlipped ? page.bounds.maxY - list.contentView.bounds.height : 0
            list.contentView.scroll(to: NSPoint(x: 0, y: y))
            list.reflectScrolledClipView(list.contentView)
            ui.settle()
            let done = try XCTUnwrap(ui.controls(NSButton.self).first { $0.title == "完成" })
            XCTAssertTrue(content.bounds.contains(done.convert(done.bounds, to: content)))
        }
        for control in ui.controls(NSButton.self) where !control.isHiddenOrHasHiddenAncestor {
            let frame = control.convert(control.bounds, to: content)
            XCTAssertGreaterThanOrEqual(frame.minX, 0, control.title)
            XCTAssertLessThanOrEqual(frame.maxX, content.bounds.width, control.title)
        }
        guard ProcessInfo.processInfo.environment["DOCKECHO_TRANSFER_RENDER"] == "1" else { return }
        let bitmap = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
        content.cacheDisplay(in: content.bounds, to: bitmap)
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(".build/transfer-7659931185/evidence")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let file = name + (compact ? "-dark.png" : "-light.png")
        try png.write(to: url.appendingPathComponent(file))
        print("AppKit: \(file) \(Int(content.bounds.width))×\(Int(content.bounds.height))")
    }

    private func key(_ window: NSWindow, _ text: String, code: UInt16, type: NSEvent.EventType = .keyDown) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: text,
            charactersIgnoringModifiers: text, isARepeat: false, keyCode: code))
    }

    func testGeneralPageGroupSelectionSpaceEscapeAndProtectedRetirement() throws {
        _ = NSApplication.shared
        let f = ShortcutFixture()
        let source = ShortcutFixture()
        defer { f.cleanUp(); source.cleanUp() }
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(".build/" + source.suite + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        DockAppearance(theme: .dark, opacity: 0.75, cornerRadius: 20).save(defaults: source.defaults)
        source.defaults.set("nextWindow", forKey: MouseGesture.scrollUp.rawValue)
        source.defaults.set("toggleMinimize", forKey: MouseGesture.activeClick.rawValue)
        source.defaults.set("list", forKey: PreviewDefaults.mode)
        f.defaults.set(PairSide.top.rawValue, forKey: PreviewDefaults.pairSide)
        source.defaults.set(PairSide.bottom.rawValue, forKey: PreviewDefaults.pairSide)
        source.defaults.set("name", forKey: FolderPreviewDefaults.sort)
        source.defaults.set(try JSONEncoder().encode(ShortcutPreference(key: f.second, enabled: true)),
                            forKey: ShortcutAction.toggleCopies.rawValue)
        try SettingsArchive(defaults: source.defaults).writeNew(url)
        let shortcuts = f.makeManager()
        shortcuts.start()
        defer { shortcuts.stop() }
        shortcuts.beginRecording(.toggleCopies)
        shortcuts.finishRecording(f.first)
        f.registrar.rejected[f.second] = .conflict
        let settings = DockEchoSettings.isolated(f.defaults, shortcuts: shortcuts)
        let existing = NSApp.windows
        var accept: ((URL?) -> Void)?
        var requests: [SettingsTransfer.Operation] = []
        let owner = DockEchoSettingsWindow(settings: settings) { operation, _, finish in
            requests.append(operation)
            accept = finish
        }
        defer { withExtendedLifetime(owner) {} }
        let window = try XCTUnwrap(NSApp.windows.first {
            !existing.contains($0) && $0.title == SettingsWindowText.title
        })
        defer { window.close() }
        let ui = LaunchGroupUI(window: window)
        ui.settle()
        func button(_ title: String) -> NSButton? { ui.controls(NSButton.self).first { $0.title == title } }
        func preview() throws {
            try ui.click("导入预览…")
            accept?(url)
            let end = Date().addingTimeInterval(3)
            while button("取消") == nil && Date() < end { ui.settle() }
            XCTAssertFalse(try XCTUnwrap(button("应用 0 项")).isEnabled)
            let position = try XCTUnwrap(button("并排时所选窗口的位置"))
            XCTAssertEqual(position.accessibilityLabel(), "并排时所选窗口的位置，本机上半，文件下半")
            XCTAssertFalse(window.isVisible)
        }
        let sidebar = try XCTUnwrap(ui.controls(NSTableView.self).first)
        func general() {
            sidebar.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            ui.settle()
        }
        for compact in [false, true] { try render(ui, "entry", compact: compact) }
        try ui.click("导出设置…")
        XCTAssertEqual(requests, [.export])
        accept?(nil)
        ui.settle()
        let before = f.defaults.persistentDomain(forName: f.suite)! as NSDictionary
        try preview()
        try ui.click("主题")
        let cancel = try XCTUnwrap(button("取消"))
        XCTAssertTrue(cancel.performKeyEquivalent(with: try key(window, "\u{1b}", code: 53)))
        ui.settle()
        XCTAssertNil(button("主题"))
        XCTAssertEqual(f.defaults.persistentDomain(forName: f.suite)! as NSDictionary, before)
        try preview()
        try ui.click("主题")
        let retired = try XCTUnwrap(button("应用 1 项"))
        settings.privacy.presentationProtected = true
        general()
        XCTAssertNil(button("导入预览…"))
        XCTAssertNil(button("导出设置…"))
        XCTAssertNil(retired.window)
        settings.privacy.presentationProtected = false
        ui.settle()
        retired.performClick(nil)
        XCTAssertNil(button("主题"))
        XCTAssertEqual(DockAppearance.load(defaults: f.defaults), DockAppearance())
        try ui.click("导入预览…")
        let pending = try XCTUnwrap(accept)
        settings.privacy.presentationProtected = true
        settings.privacy.presentationProtected = false
        general()
        pending(url)
        ui.settle()
        XCTAssertNil(button("取消"))
        try preview()
        let group = try XCTUnwrap(ui.controls(NSButton.self).first { $0.accessibilityLabel() == "全选副本外观" })
        group.performClick(nil)
        ui.settle()
        XCTAssertEqual(button("主题")?.state, .on)
        XCTAssertEqual(button("圆角")?.state, .on)
        let opacity = try XCTUnwrap(button("背景不透明度"))
        XCTAssertTrue(window.makeFirstResponder(opacity))
        XCTAssertTrue(window.firstResponder === opacity)
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            window.sendEvent(try key(window, " ", code: 49, type: type))
        }
        ui.settle()
        XCTAssertEqual(opacity.state, .off)
        try ui.click("向上滚动")
        try ui.click("显示或隐藏副本")
        for compact in [false, true] { try render(ui, "preview", compact: compact) }
        XCTAssertEqual(DockAppearance.load(defaults: f.defaults), DockAppearance())
        try ui.click("应用 4 项")
        XCTAssertEqual(DockAppearance.load(defaults: f.defaults), DockAppearance(theme: .dark, cornerRadius: 20))
        XCTAssertEqual(MouseGesture.scrollUp.action(in: f.defaults), .nextWindow)
        XCTAssertEqual(MouseGesture.activeClick.action(in: f.defaults), .off)
        XCTAssertEqual(shortcuts.choices[.toggleCopies]?.key, f.first)
        XCTAssertNotNil(f.registrar.callbacks[f.first])
        XCTAssertEqual(f.registrar.attempts, 2)
        for compact in [false, true] { try render(ui, "results", compact: compact) }
        try render(ui, "conflict", compact: true)
        try ui.click("完成")
        XCTAssertNotNil(button("导入预览…"))
        XCTAssertNil(button("完成"))
        print("AppKit keyboard: group 3 → Space 2, Esc zero writes, protected callbacks retired")
    }
}
