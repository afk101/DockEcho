import CoreAudio
import SwiftUI
import XCTest
@testable import DockEcho

@MainActor
final class AudioOutputPanelTests: XCTestCase {
    private let suite = "DockEcho.AudioPanel." + UUID().uuidString
    private lazy var defaults = UserDefaults(suiteName: suite)!
    private let receiver = OutputReceiver()
    private var viewport = NSRect(x: 80, y: 80, width: 650, height: 800)
    private var window: NSPanel?
    private lazy var tools = ToolPanel(defaults: defaults, audioHAL: receiver, viewport: { [unowned self] _ in
        self.viewport
    }) { [unowned self] in self.window = $0 }

    private func clean() {
        tools.close()
        defaults.removePersistentDomain(forName: suite)
    }

    private func settingsUI() -> LaunchGroupUI {
        let view = NSHostingView(rootView: VStack(alignment: .leading, spacing: SettingsWindowLayout.sectionGap) {
            Text("小工具").font(.title.bold())
            ToolSettingsPage(defaults: defaults)
        }.defaultAppStorage(defaults).frame(width: 410).padding(24)
            .background(Color(nsColor: .windowBackgroundColor)))
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.contentView = view
        let ui = LaunchGroupUI(window: panel)
        ui.settle()
        return ui
    }

    func testStatusMenuSwitchKeyboardReadbackAndRetirement() throws {
        _ = NSApplication.shared
        defer { clean() }
        let settings = DockEchoSettings.isolated(defaults)
        settings.controller.panels.tools = tools
        let app = AppDelegate(settings: settings, notifications: NotificationCenter(), permissionState: { (false, false) })
        let menu = app.startCommands()
        let terminate = Notification(name: NSApplication.willTerminateNotification)
        defer { app.applicationWillTerminate(terminate) }
        let entry = try XCTUnwrap(menu.item(withTitle: ToolLayout.menuTitle))
        let protect = try XCTUnwrap(menu.item(withTitle: "演示保护"))
        func press(_ item: NSMenuItem) { menu.performActionForItem(at: menu.index(of: item)) }
        let page = settingsUI()
        defer { page.window.close() }
        let switches = page.controls(NSSwitch.self).sorted {
            $0.convert($0.bounds, to: nil).midY > $1.convert($1.bounds, to: nil).midY
        }
        let master = try XCTUnwrap(switches.first)
        let audio = try XCTUnwrap(switches.dropFirst(5).first)
        XCTAssertTrue(entry.isHidden)
        XCTAssertEqual(audio.state, .off)
        master.performClick(nil)
        page.settle()
        XCTAssertFalse(entry.isHidden)
        press(entry)
        let panel = try XCTUnwrap(window)
        let ui = LaunchGroupUI(window: panel)
        ui.settle()
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
        XCTAssertNil(receiver.listener)
        XCTAssertEqual(receiver.state.reads, 0)
        audio.performClick(nil)
        awaitOutput { self.tools.audio.outputs != nil }
        page.settle()
        XCTAssertEqual(audio.state, .on)
        XCTAssertTrue(defaults.bool(forKey: "toolsAudioOutput"))
        XCTAssertFalse(defaults.bool(forKey: ToolPreferences.musicKey))
        try capture(page, "settings-light", .aqua)
        try capture(page, "settings-dark", .darkAqua)
        let initial = try XCTUnwrap(tools.audio.outputs)
        XCTAssertEqual(initial.current?.object, 41)
        XCTAssertEqual(initial.devices.map(initial.detail), ["USB · 1 号", "USB · 2 号"])
        let old = try XCTUnwrap(receiver.listener)
        audio.performClick(nil)
        ui.settle()
        XCTAssertNil(tools.audio.outputs)
        XCTAssertNil(receiver.listener)
        XCTAssertTrue(ui.controls(NSButton.self).allSatisfy { $0.title != "切换" })
        audio.performClick(nil)
        awaitOutput { self.tools.audio.outputs == initial }
        let reads = receiver.state.reads
        old(kAudioHardwarePropertyDefaultOutputDevice)
        ui.settle()
        XCTAssertEqual(receiver.state.reads, reads)
        XCTAssertTrue(receiver.state.writes.isEmpty)

        defaults.set(false, forKey: ToolPreferences.clockKey)
        ui.settle()
        try capture(ui, "before-light", .aqua)
        let button = try XCTUnwrap(ui.controls(NSButton.self).first { $0.title == "切换" })
        XCTAssertTrue(panel.makeFirstResponder(button))
        XCTAssertTrue(panel.firstResponder === button)
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            let space = try XCTUnwrap(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [],
                timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: " ",
                charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49))
            panel.sendEvent(space)
        }
        awaitOutput { self.receiver.state.writes == [42] }
        receiver.listener?(kAudioHardwarePropertyDefaultOutputDevice)
        awaitOutput { self.tools.audio.feedback == .switched }
        XCTAssertEqual(tools.audio.outputs?.current?.object, 42)
        XCTAssertEqual(receiver.state.current, 42)
        try capture(ui, "after-dark", .darkAqua)
        print("Controlled: keyboard 41 → 42, write IDs \(receiver.state.writes), confirmed after default notification")
        let stale = try XCTUnwrap(receiver.listener)
        press(protect)
        XCTAssertTrue(entry.isHidden)
        XCTAssertNil(panel.contentView)
        XCTAssertNil(tools.audio.outputs)
        XCTAssertNil(receiver.listener)
        press(protect)
        let before = receiver.state.reads
        stale(kAudioHardwarePropertyDevices)
        ui.settle()
        XCTAssertNil(tools.audio.session)
        XCTAssertEqual(receiver.state.reads, before)
        press(entry)
        awaitOutput { self.tools.audio.outputs?.current?.object == 42 }
        XCTAssertEqual(receiver.state.reads, before + 1)
        XCTAssertFalse(window === panel)
        try XCTUnwrap(window).close()
        XCTAssertNil(receiver.listener)
        XCTAssertNil(tools.audio.outputs)
        press(entry)
        awaitOutput { self.tools.audio.outputs != nil }
        defaults.set(false, forKey: ToolPreferences.enabledKey)
        XCTAssertNil(receiver.listener)
        XCTAssertNil(window?.contentView)
        defaults.set(true, forKey: ToolPreferences.enabledKey)
        XCTAssertNil(tools.audio.session)
        press(entry)
        awaitOutput { self.tools.audio.outputs != nil }
        app.applicationWillTerminate(terminate)
        XCTAssertNil(window?.contentView)
        XCTAssertNil(receiver.listener)
        XCTAssertNil(tools.audio.outputs)
        XCTAssertEqual(receiver.removals, 5)
        XCTAssertEqual(receiver.state.writes, [42])
        let values = defaults.persistentDomain(forName: suite) ?? [:]
        XCTAssertFalse(String(describing: values).contains("录音室"))
        XCTAssertFalse(String(describing: values).contains("usb."))
        print("Controlled: 5 observer lifetimes retired (output, protection, close, master, termination)")
    }

    /// Only this opt-in test touches the Mac's actual audio devices. No selections, names, UIDs or images.
    func testReadOnlySystemPanel() throws {
        guard ProcessInfo.processInfo.environment["DOCKECHO_AUDIO_READ"] == "1" else {
            throw XCTSkip("Read-only hardware check not requested")
        }
        _ = NSApplication.shared
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: ToolPreferences.enabledKey)
        defaults.set(true, forKey: ToolPreferences.audioOutputKey)
        let reader = CoreAudioOutput()
        let panel = ToolPanel(defaults: defaults, audioHAL: reader, viewport: { _ in self.viewport }) {
            XCTAssertFalse($0.isVisible)
        }
        defer { panel.close() }
        panel.show()
        awaitOutput { panel.audio.feedback != .reading }
        let snapshot = try XCTUnwrap(panel.audio.outputs)
        let current = try XCTUnwrap(reader.value(AudioObjectID(kAudioObjectSystemObject),
            kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal))
        XCTAssertTrue(snapshot.current?.object == current || (snapshot.current == nil && current == kAudioObjectUnknown))
        print("CoreAudio read only: \(snapshot.devices.count) eligible, current matched: \(snapshot.current != nil)")
        panel.close()
        XCTAssertNil(panel.audio.session)
        XCTAssertNil(panel.audio.outputs)
    }

    func testCompactLongLabelsVirtualOutputRejectionAndUnplug() throws {
        _ = NSApplication.shared
        defer { clean() }
        receiver.edit {
            $0.ports += [.init(object: 43, uid: "input", channels: false),
                         .init(object: 44, uid: "mix", name: "播客混音", transport: kAudioDeviceTransportTypeVirtual),
                         .init(object: 45, uid: "screen", name: "剪辑工作台 · 超高清参考显示器 · 这是一个很长的设备名称 · 右屏",
                               transport: kAudioDeviceTransportTypeHDMI)]
            $0.reject = true
        }
        defaults.set(true, forKey: ToolPreferences.enabledKey)
        defaults.set(false, forKey: ToolPreferences.clockKey)
        defaults.set(true, forKey: ToolPreferences.audioOutputKey)
        defaults.set(true, forKey: ToolPreferences.musicKey)
        XCTAssertEqual(receiver.state.reads, 0)
        tools.show()
        awaitOutput { self.tools.audio.outputs?.devices.count == 4 }
        let ui = LaunchGroupUI(window: try XCTUnwrap(window))
        try capture(ui, "panel-light", .aqua)
        XCTAssertFalse(receiver.state.namesRead.contains(43))
        try ui.click("切换")
        awaitOutput { self.tools.audio.feedback == .denied }
        XCTAssertEqual(tools.audio.outputs?.current?.object, 41)
        XCTAssertEqual(receiver.state.writes.count, 1)
        viewport.size = NSSize(width: 316, height: 290)
        tools.show()
        try capture(ui, "compact-top", .darkAqua)
        XCTAssertTrue(viewport.contains(ui.window.frame))
        let scroll = try XCTUnwrap(ui.controls(NSScrollView.self).first)
        let document = try XCTUnwrap(scroll.documentView)
        let bottom = document.bounds.height - scroll.contentView.bounds.height
        XCTAssertGreaterThan(bottom, 0)
        XCTAssertLessThanOrEqual(document.bounds.width, scroll.contentView.bounds.width)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: bottom))
        scroll.reflectScrolledClipView(scroll.contentView)
        try capture(ui, "compact-bottom", .darkAqua)
        XCTAssertEqual(scroll.contentView.bounds.minY, bottom, accuracy: 1)
        receiver.edit { $0.ports = []; $0.current = kAudioObjectUnknown }
        try ui.click("切换")
        awaitOutput { self.tools.audio.outputs?.devices.isEmpty == true }
        XCTAssertEqual(tools.audio.feedback, .unavailable)
        try ui.click("刷新")
        awaitOutput { self.tools.audio.feedback == .idle }
        try capture(ui, "empty", .aqua)
        XCTAssertFalse(ui.controls(NSButton.self).contains { $0.title == "切换" })
        XCTAssertEqual(receiver.state.writes.count, 1)
    }

    private func capture(_ ui: LaunchGroupUI, _ name: String, _ appearance: NSAppearance.Name) throws {
        ui.window.appearance = NSAppearance(named: appearance)
        ui.settle()
        ui.settle() // allow the native switch to finish its own visual update
        try ui.capture(name)
        guard ProcessInfo.processInfo.environment["DOCKECHO_AUDIO_RENDER"] == "1" else { return }
        let view = try XCTUnwrap(ui.window.contentView)
        view.displayIfNeeded()
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(".build/audio-output-7659679286/evidence")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: folder.appendingPathComponent(name + ".png"))
        print("AppKit: \(name) \(bitmap.pixelsWide) × \(bitmap.pixelsHigh)")
    }
}
