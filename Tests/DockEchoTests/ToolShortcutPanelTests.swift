import CoreAudio
import Carbon.HIToolbox
import SwiftUI
import XCTest
@testable import DockEcho

@MainActor
final class ToolShortcutPanelTests: XCTestCase {
    private let f = ShortcutFixture()
    private let hal = OutputReceiver()
    private let apps = ToolApplications()
    private var viewport: NSRect? = NSRect(x: 100, y: 100, width: 316, height: 290)
    private var targets = [CGDirectDisplayID?]()
    private var windows = [NSPanel]()
    private var launches = [URL]()
    private lazy var receiver = ToolLauncher { [unowned self] url, _ in
        self.launches.append(url)
        return (url, "example.synthetic")
    }
    private lazy var tools = ToolPanel(defaults: f.defaults, audioHAL: hal, appLauncher: receiver, viewport: { [unowned self] screen in
        self.targets.append(screen.map(ScreenGeometry.displayID))
        return self.viewport
    }, present: { [unowned self] in self.windows.append($0) })

    private func clean() {
        tools.close()
        f.cleanUp()
        apps.clean()
    }

    func testUnknownDestinationAndDisabledCardsReturnToTopWithoutChangingPreferences() throws {
        defer { f.cleanUp() }
        let defaults = f.defaults
        let key = ToolPreferences.shortcutDestinationKey
        XCTAssertEqual(defaults.toolShortcutDestination, .top)
        XCTAssertNil(defaults.object(forKey: key))
        defaults.set("newer", forKey: key)
        XCTAssertEqual(defaults.toolShortcutDestination, .top)
        for (destination, flag) in [(ToolDestination.audioOutput, ToolPreferences.audioOutputKey),
                                    (.launcher, ToolPreferences.launcherKey)] {
            defaults.set(destination.rawValue, forKey: key)
            let fallback = ToolShortcutLanding(displayID: 42, defaults: defaults)
            XCTAssertEqual(fallback.destination, .top)
            XCTAssertTrue(try XCTUnwrap(fallback.notice).contains(destination.title))
            XCTAssertNil(defaults.object(forKey: flag))
            XCTAssertEqual(defaults.toolShortcutDestination, destination)
            defaults.set(true, forKey: flag)
            let open = ToolShortcutLanding(displayID: 42, defaults: defaults)
            XCTAssertEqual(open.destination, destination)
            XCTAssertEqual(open.displayID, 42)
            XCTAssertNil(open.notice)
            XCTAssertNotEqual(open.id, fallback.id)
        }
        XCTAssertFalse(SettingsArchive(defaults: defaults).items.map(\.id).contains(key))
    }

    func testShortcutRoutesOnlyToSavedScreenAndMenuStillUsesOrdinaryPanel() throws {
        _ = NSApplication.shared
        defer { clean() }
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let id = ScreenGeometry.displayID(screen)
        let keys = DockEchoShortcuts(defaults: f.defaults, registrar: f.registrar, notifications: f.center) { self.f.display }
        let settings = DockEchoSettings.isolated(f.defaults, shortcuts: keys)
        settings.controller.panels.tools = tools
        let app = AppDelegate(settings: settings, notifications: f.center, permissionState: { (false, false) })
        let menu = app.startCommands()
        defer { app.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
        f.defaults.set(true, forKey: ToolPreferences.enabledKey)
        keys.beginRecording(.openTools)
        keys.finishRecording(f.first)
        let press = try XCTUnwrap(f.registrar.callbacks[f.first])
        f.display = .max
        press()
        XCTAssertTrue(windows.isEmpty)
        f.display = id
        press()
        let panel = try XCTUnwrap(windows.first)
        let ui = LaunchGroupUI(window: panel)
        ui.settle()
        XCTAssertTrue(panel.firstResponder is ToolShortcutFocus.Marker)
        XCTAssertEqual(targets, [id])
        f.display = .max
        press()
        XCTAssertEqual(windows.count, 1)
        XCTAssertEqual(hal.state.reads, 0)
        let item = try XCTUnwrap(menu.item(withTitle: ToolLayout.menuTitle))
        menu.performActionForItem(at: menu.index(of: item))
        ui.settle()
        XCTAssertTrue(ui.controls(ToolShortcutFocus.Marker.self).isEmpty)
        XCTAssertEqual(targets, [id, nil])
        XCTAssertTrue(windows.last === panel)
        settings.privacy.presentationProtected = true
        XCTAssertNil(panel.contentView)
        XCTAssertTrue(f.registrar.callbacks.isEmpty)
        settings.privacy.presentationProtected = false
        press()
        XCTAssertEqual(windows.count, 2)
        f.display = id
        try XCTUnwrap(f.registrar.callbacks[f.first])()
        XCTAssertEqual(windows.count, 3)
        viewport = nil
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: NSApp)
        XCTAssertNil(windows.last?.contentView)
        XCTAssertEqual(targets, [id, nil, id, id])
        XCTAssertTrue(hal.state.writes.isEmpty)
    }

    private func configure() throws {
        for key in [ToolPreferences.enabledKey, ToolPreferences.audioOutputKey, ToolPreferences.musicKey,
                    ToolPreferences.launcherKey, ToolPreferences.weatherKey] { f.defaults.set(true, forKey: key) }
        let sample = try apps.make("工作台 · Studio Workstation International Edition · 参考显示器")
        f.defaults.set(try XCTUnwrap(ToolLauncher.adding(sample, to: Data())), forKey: ToolPreferences.applicationsKey)
        hal.edit {
            $0.ports.append(.init(object: 43, uid: "usb.C",
                name: "录音室 · Studio Workstation International Edition · 参考显示器 · 右侧输出"))
        }
    }

    func testCompactDestinationsDoNotRepeatOnRefreshOrSendActions() throws {
        _ = NSApplication.shared
        defer { clean() }
        try configure()
        let screen = try XCTUnwrap(NSScreen.screens.first)
        func request(_ target: ToolDestination) {
            f.defaults.set(target.rawValue, forKey: ToolPreferences.shortcutDestinationKey)
            tools.showFromShortcut(on: screen)
        }
        request(.launcher)
        let panel = try XCTUnwrap(windows.first)
        let ui = LaunchGroupUI(window: panel)
        awaitOutput { self.tools.audio.outputs != nil }
        ui.settle()
        let scroll = try XCTUnwrap(ui.controls(NSScrollView.self).first)
        let document = try XCTUnwrap(scroll.documentView)
        let clip = scroll.contentView
        func capture(_ name: String, _ appearance: NSAppearance.Name, _ label: String) throws {
            panel.appearance = NSAppearance(named: appearance)
            ui.settle()
            let marker = try XCTUnwrap(panel.firstResponder as? ToolShortcutFocus.Marker)
            XCTAssertEqual(marker.accessibilityLabel(), label)
            XCTAssertEqual(ui.controls(ToolShortcutFocus.Marker.self).count, 1)
            let frame = marker.convert(marker.bounds, to: document)
            XCTAssertTrue(clip.bounds.contains(NSPoint(x: frame.midX, y: frame.minY)))
            XCTAssertLessThanOrEqual(document.bounds.width, clip.bounds.width)
            try ui.capture("tool-shortcut-" + name)
        }
        try capture("launcher-dark", .darkAqua, "小工具，应用启动器")
        try capture("launcher-light", .aqua, "小工具，应用启动器")
        XCTAssertEqual(clip.bounds.maxY, document.bounds.maxY, accuracy: 1)
        request(.audioOutput)
        try capture("audio-light", .aqua, "小工具，声音输出")
        let first = try XCTUnwrap(ui.controls(NSButton.self).first { $0.title == "切换" })
        XCTAssertTrue(clip.bounds.contains(first.convert(first.bounds, to: document)))
        XCTAssertGreaterThan(clip.bounds.minY, 0)
        let tab = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: panel.windowNumber, context: nil, characters: "\t", charactersIgnoringModifiers: "\t",
            isARepeat: false, keyCode: UInt16(kVK_Tab)))
        panel.sendEvent(tab)
        XCTAssertTrue(panel.firstResponder === first)
        clip.scroll(to: .zero)
        scroll.reflectScrolledClipView(clip)
        let reads = hal.state.reads
        hal.listener?(kAudioHardwarePropertyDevices)
        awaitOutput { self.hal.state.reads > reads }
        ui.settle()
        XCTAssertEqual(clip.bounds.minY, 0, accuracy: 1)
        XCTAssertTrue(panel.firstResponder === first)
        request(.audioOutput)
        try capture("audio-dark", .darkAqua, "小工具，声音输出")
        XCTAssertGreaterThan(clip.bounds.minY, 0)
        request(.top)
        try capture("top-light", .aqua, "小工具，顶部")
        XCTAssertEqual(clip.bounds.minY, 0, accuracy: 1)
        f.defaults.set(false, forKey: ToolPreferences.audioOutputKey)
        request(.audioOutput)
        try capture("fallback-dark", .darkAqua, "“声音输出”未开启，已回到顶部。")
        XCTAssertNil(hal.listener)
        XCTAssertEqual(clip.bounds.minY, 0, accuracy: 1)
        XCTAssertTrue(windows.allSatisfy { $0 === panel })
        XCTAssertTrue(hal.state.writes.isEmpty)
        XCTAssertTrue(launches.isEmpty)
        XCTAssertEqual(hal.state.current, 41)
        f.defaults.set(false, forKey: ToolPreferences.enabledKey)
        XCTAssertNil(panel.contentView)
    }

    func testLauncherFocusKeepsNumberShortcutButDoesNotLaunchOnEntry() throws {
        _ = NSApplication.shared
        defer { clean() }
        try configure()
        f.defaults.set(ToolDestination.launcher.rawValue, forKey: ToolPreferences.shortcutDestinationKey)
        tools.showFromShortcut(on: try XCTUnwrap(NSScreen.screens.first))
        let panel = try XCTUnwrap(windows.first)
        let ui = LaunchGroupUI(window: panel)
        awaitOutput { self.tools.audio.outputs != nil }
        ui.settle()
        let marker = try XCTUnwrap(panel.firstResponder as? ToolShortcutFocus.Marker)
        XCTAssertTrue(marker.accessibilityHelp()?.contains("⌘1") == true)
        XCTAssertTrue(launches.isEmpty)
        let key = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: "1",
            charactersIgnoringModifiers: "1", isARepeat: false, keyCode: UInt16(kVK_ANSI_1)))
        XCTAssertTrue(panel.performKeyEquivalent(with: key))
        ui.settle()
        let data = try XCTUnwrap(f.defaults.data(forKey: ToolPreferences.applicationsKey))
        XCTAssertEqual(launches, ToolLauncher.pins(in: data).map(\.url))
        XCTAssertEqual(launches.count, 1)
        XCTAssertTrue(hal.state.writes.isEmpty)
    }

    func testMarkerAttachedAfterUpdateStillPositionsExactlyOnce() throws {
        _ = NSApplication.shared
        defer { f.cleanUp() }
        let frame = try XCTUnwrap(viewport)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        let ui = LaunchGroupUI(window: panel)
        let scroll = NSScrollView(frame: NSRect(origin: .zero, size: frame.size))
        panel.contentView = scroll
        let document = NSView(frame: NSRect(x: 0, y: 0, width: frame.width, height: 700))
        scroll.documentView = document
        let navigation = ToolPanelNavigation()
        f.defaults.set(true, forKey: ToolPreferences.launcherKey)
        f.defaults.set(ToolDestination.launcher.rawValue, forKey: ToolPreferences.shortcutDestinationKey)
        let landing = ToolShortcutLanding(displayID: 42, defaults: f.defaults)
        navigation.request = landing
        let marker = ToolShortcutFocus.Marker(frame: NSRect(x: 0, y: 320, width: 280, height: 80))
        let target = ToolShortcutFocus(navigation: navigation, request: landing, waiting: false)
        marker.target = target
        ui.settle()
        XCTAssertNil(marker.window)
        document.addSubview(marker)
        ui.settle()
        XCTAssertTrue(panel.firstResponder === marker)
        XCTAssertEqual(scroll.contentView.bounds.minY, marker.frame.minY - ToolLayout.gap / 2, accuracy: 1)
        scroll.contentView.scroll(to: .zero)
        marker.target = target
        ui.settle()
        XCTAssertEqual(scroll.contentView.bounds.minY, 0, accuracy: 1)
    }

    func testLateInitialAudioReadCannotReclaimLauncherFocusOrRevealItAgain() throws {
        _ = NSApplication.shared
        defer { clean() }
        try configure()
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        hal.edit { $0.beforeCurrent = { _ = gate.wait(timeout: .now() + 3) } }
        f.defaults.set(ToolDestination.launcher.rawValue, forKey: ToolPreferences.shortcutDestinationKey)
        let before = f.defaults.persistentDomain(forName: f.suite) as NSDictionary?
        tools.showFromShortcut(on: try XCTUnwrap(NSScreen.screens.first))
        let panel = try XCTUnwrap(windows.first)
        let ui = LaunchGroupUI(window: panel)
        ui.settle()
        XCTAssertEqual(tools.audio.feedback, .reading)
        XCTAssertTrue(panel.firstResponder is ToolShortcutFocus.Marker)
        let field = try XCTUnwrap(ui.controls(NSTextField.self).first { $0.isEditable })
        XCTAssertTrue(panel.makeFirstResponder(field))
        let editor = try XCTUnwrap(field.currentEditor())
        let scroll = try XCTUnwrap(ui.controls(NSScrollView.self).first)
        scroll.contentView.scroll(to: .zero)
        gate.signal()
        awaitOutput { self.tools.audio.outputs != nil }
        ui.settle()
        XCTAssertTrue(panel.firstResponder === editor)
        XCTAssertEqual(scroll.contentView.bounds.minY, 0, accuracy: 1)
        XCTAssertTrue(hal.state.writes.isEmpty)
        XCTAssertEqual(before, f.defaults.persistentDomain(forName: f.suite) as NSDictionary?)
    }
}
