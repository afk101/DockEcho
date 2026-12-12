import SwiftUI
import XCTest
@testable import DockEcho

/// Host real controls, never make a window visible or post an event to the system.
@MainActor
final class ToolInterfaceTests: XCTestCase {
    private let keys = ["toolsEnabled", "toolsClock", "toolsClockSeconds", "toolsWeather",
                        "toolsMusic", "toolsAudioOutput", "toolsLauncher"]

    private func descendants<T: NSView>(_ type: T.Type, in root: NSView) -> [T] {
        root.subviews.flatMap { child in
            if let match = child as? T { return [match] }
            return descendants(type, in: child)
        }
    }

    private func settle(_ view: NSView) {
        view.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        view.layoutSubtreeIfNeeded()
    }

    private func fixture<V: View>(_ view: V) -> NSPanel {
        let host = NSHostingView(rootView: view)
        let window = NSPanel(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.setContentSize(host.fittingSize)
        settle(host)
        XCTAssertFalse(window.isVisible)
        return window
    }

    private func settings(_ defaults: UserDefaults) -> NSPanel {
        fixture(ToolSettingsPage().defaultAppStorage(defaults).padding(18).frame(width: 364)
            .background(Color(nsColor: .windowBackgroundColor)))
    }

    private func switches(_ window: NSPanel) throws -> [NSSwitch] {
        let root = try XCTUnwrap(window.contentView)
        let result = descendants(NSSwitch.self, in: root).sorted {
            $0.convert($0.bounds, to: root).minY < $1.convert($1.bounds, to: root).minY
        }
        return try XCTUnwrap(result.count == keys.count ? result : nil, "应有七个独立的设置开关，实际为 \(result.count)")
    }

    func testSettingsReopenFocusAndIndependentTools() throws {
        _ = NSApplication.shared
        let suite = "tools-settings." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let page = settings(defaults)
        defer { page.close() }
        let controls = try switches(page)
        XCTAssertEqual(controls.map(\.state), [.off, .on, .off, .off, .off, .off, .off])
        page.recalculateKeyViewLoop()
        var focusOrder = [NSSwitch]()
        var next: NSView? = controls.first
        var visited = Set<ObjectIdentifier>()
        while let view = next, visited.insert(ObjectIdentifier(view)).inserted {
            if let control = view as? NSSwitch { focusOrder.append(control) }
            next = view.nextKeyView
        }
        XCTAssertEqual(focusOrder, controls)
        for control in focusOrder {
            XCTAssertTrue(page.makeFirstResponder(control))
            XCTAssertTrue(page.firstResponder === control)
        }
        func change(_ index: Int, _ state: NSControl.StateValue) {
            let control = controls[index]
            control.state = state
            XCTAssertTrue(control.sendAction(control.action, to: control.target))
            settle(control)
            XCTAssertEqual(defaults.bool(forKey: keys[index]), state == .on)
        }
        change(0, .on)
        change(2, .on)
        var presented: NSPanel?
        let controller = ToolPanel(defaults: defaults, viewport: { _ in
            NSRect(x: 100, y: 80, width: 600, height: 800)
        }) { presented = $0 }
        defer { controller.close() }
        controller.show()
        let panel = try XCTUnwrap(presented)
        let root = try XCTUnwrap(panel.contentView)
        settle(root)
        let initial = panel.frame.height
        change(3, .on)
        let weather = panel.frame.height
        XCTAssertGreaterThan(weather, initial)
        let input = try XCTUnwrap(descendants(NSTextField.self, in: root).first { $0.isEditable })
        XCTAssertTrue(panel.makeFirstResponder(input))
        panel.makeFirstResponder(nil)
        change(4, .on)
        let music = panel.frame.height
        XCTAssertGreaterThan(music, weather)
        change(6, .on)
        let all = panel.frame.height
        XCTAssertGreaterThan(all, music)
        change(1, .off)
        XCTAssertFalse(controls[2].isEnabled)
        XCTAssertLessThan(panel.frame.height, all)
        change(3, .off)
        XCTAssertFalse(descendants(NSTextField.self, in: root).contains { $0.isEditable })
        change(4, .off)
        let launcherOnly = panel.frame.height
        change(6, .off)
        XCTAssertLessThan(panel.frame.height, launcherOnly)
        XCTAssertNotNil(panel.contentView)
        change(6, .on)
        change(0, .off)
        XCTAssertNil(panel.contentView)
        change(5, .on) // saving while closed must not open the panel
        XCTAssertNil(panel.contentView)
        let second = settings(try XCTUnwrap(UserDefaults(suiteName: suite)))
        defer { second.close() }
        let restored = try switches(second)
        XCTAssertEqual(restored.map(\.state), [.off, .off, .on, .off, .off, .on, .on])
        XCTAssertFalse(restored[2].isEnabled)
    }

    func testSecondKeyboardShortcutUsesTheSelectedCopy() throws {
        for apps in ToolApplications.locations { try checkShortcut(apps) }
    }

    private func checkShortcut(_ apps: ToolApplications) throws {
        _ = NSApplication.shared
        let suite = "tools-keyboard." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { apps.clean(); defaults.removePersistentDomain(forName: suite) }
        let first = try apps.make("画板")
        let second = try apps.make("笔记")
        let one = try XCTUnwrap(ToolLauncher.adding(first, to: Data()))
        let two = try XCTUnwrap(ToolLauncher.adding(second, to: one))
        defaults.set(two, forKey: "toolsPinnedApplications")
        var opened: [URL] = []
        let receiver = ToolLauncher { url, config in
            XCTAssertFalse(config.allowsRunningApplicationSubstitution)
            opened.append(url)
            return (url, "example.synthetic")
        }
        let window = fixture(LauncherCard(launcher: receiver).defaultAppStorage(defaults).frame(width: 320))
        defer { window.close() }
        let key = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "2",
            charactersIgnoringModifiers: "2", isARepeat: false, keyCode: 19))
        XCTAssertTrue(opened.isEmpty)
        XCTAssertTrue(window.performKeyEquivalent(with: key))
        settle(try XCTUnwrap(window.contentView))
        XCTAssertNotEqual(first.standardizedFileURL, second.standardizedFileURL)
        XCTAssertEqual(opened.map(\.standardizedFileURL), [second.standardizedFileURL])
    }

    func testOffscreenAppearancesAndCompactScroll() throws {
        _ = NSApplication.shared
        let suite = "tools-capture." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let apps = ToolApplications()
        defer { apps.clean(); defaults.removePersistentDomain(forName: suite) }
        for key in keys { defaults.set(true, forKey: key) }
        let page = settings(defaults)
        try capture(page, "settings-light", .aqua)
        try capture(page, "settings-dark", .darkAqua)
        page.close()
        // Keep the original four-tool captures isolated from real hardware.
        defaults.set(false, forKey: "toolsAudioOutput")

        var data = Data()
        for name in ["画板", "笔记"] {
            data = try XCTUnwrap(ToolLauncher.adding(try apps.make(name), to: data))
        }
        defaults.set(data, forKey: "toolsPinnedApplications")
        var presented: NSPanel?
        var frame = NSRect(x: 200, y: 80, width: 650, height: 800)
        let controller = ToolPanel(defaults: defaults, viewport: { _ in frame }) { presented = $0 }
        defer { controller.close() }
        controller.show()
        let window = try XCTUnwrap(presented)
        try capture(window, "panel-light", .aqua)
        try capture(window, "panel-dark", .darkAqua)
        XCTAssertTrue(frame.contains(window.frame))
        frame = NSRect(x: 120, y: 120, width: 316, height: 290)
        controller.show()
        try capture(window, "compact-top", .darkAqua)
        XCTAssertTrue(frame.contains(window.frame))
        let root = try XCTUnwrap(window.contentView)
        let scroll = try XCTUnwrap(descendants(NSScrollView.self, in: root).first)
        let document = try XCTUnwrap(scroll.documentView)
        let last = document.bounds.height - scroll.contentView.bounds.height
        XCTAssertGreaterThan(last, 0)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: last))
        scroll.reflectScrolledClipView(scroll.contentView)
        try capture(window, "compact-bottom", .darkAqua)
        XCTAssertEqual(scroll.contentView.bounds.minY, last, accuracy: 1)
        XCTAssertLessThanOrEqual(document.bounds.width, scroll.contentView.bounds.width)
    }

    private func capture(_ window: NSPanel, _ file: String, _ appearance: NSAppearance.Name) throws {
        XCTAssertFalse(window.isVisible)
        window.appearance = NSAppearance(named: appearance)
        let view = try XCTUnwrap(window.contentView)
        settle(view)
        view.displayIfNeeded()
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        let output = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(".build/dockecho-tools")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        try png.write(to: output.appendingPathComponent(file + ".png"))
    }
}
