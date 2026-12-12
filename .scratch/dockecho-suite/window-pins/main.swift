import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Combine
import SwiftUI

private let output = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()

@MainActor
final class NoKeys: ShortcutRegistrar {
    func register(_ key: ShortcutKey, onPress: @escaping () -> Void) throws -> AnyCancellable {
        fatalError("No global shortcuts in this test")
    }
}

final class Child {
    let task = Process(), input = Pipe(), replies = Pipe()
    let owner: WindowSearchApp

    init() throws {
        task.executableURL = output.appendingPathComponent("Receiver")
        task.standardInput = input
        task.standardOutput = replies
        try task.run()
        let pid = task.processIdentifier
        let ready = String(decoding: replies.fileHandleForReading.availableData, as: UTF8.self)
        precondition(ready == "ready=\(pid)\n" && task.isRunning)
        let process = NSRunningApplication(processIdentifier: pid)!
        precondition(process.activationPolicy == .prohibited && !process.isActive && !process.isHidden)
        owner = WindowSearchApp(pid: pid, bundleID: "org.example.WindowPinReceiver", name: "示例编辑器", process: process)
    }

    func command(_ request: String) -> String {
        input.fileHandleForWriting.write(Data((request + "\n").utf8))
        let reply = String(decoding: replies.fileHandleForReading.availableData, as: UTF8.self)
        precondition(reply.hasSuffix("\n") && task.isRunning)
        return String(reply.dropLast())
    }

    func stop() {
        input.fileHandleForWriting.closeFile()
        task.waitUntilExit()
        precondition(task.terminationStatus == 0)
    }
}

@MainActor func wait(_ test: () -> Bool) {
    let end = Date().addingTimeInterval(3)
    while !test() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    precondition(test(), "No result from the owned AX receiver")
}

@MainActor func key(_ panel: WindowPinPanel, _ code: Int) {
    let character = [kVK_DownArrow: NSDownArrowFunctionKey, kVK_Return: 13, kVK_Escape: 27][code]!
    let text = String(UnicodeScalar(character)!)
    let flags: NSEvent.ModifierFlags = character > 255 ? [.numericPad, .function] : []
    panel.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
        windowNumber: panel.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text,
        isARepeat: false, keyCode: UInt16(code))!)
}

@MainActor func draw(_ content: NSView, _ name: String, dark: Bool) throws {
    let window = content.window!
    precondition(!window.isVisible)
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    content.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.10))
    content.layoutSubtreeIfNeeded()
    let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds)!
    content.cacheDisplay(in: content.bounds, to: bitmap)
    let url = output.appendingPathComponent(name + (dark ? "-dark.png" : "-light.png"))
    try bitmap.representation(using: .png, properties: [:])!.write(to: url)
    print(url.lastPathComponent, bitmap.pixelsWide, bitmap.pixelsHigh)
}

@MainActor func drawSettings(_ options: PreviewPreferences) throws {
    for dark in [false, true] {
        let page = NSHostingView(rootView: PreviewSettingsPage(preferences: options)
            .frame(width: dark ? 340 : 480).padding(20).background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, dark ? .dark : .light))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: page.fittingSize), styleMask: .borderless,
                              backing: .buffered, defer: true)
        window.contentView = page
        try draw(page, "settings", dark: dark)
    }
}

@MainActor func clickCopy(_ panels: DockPanels, on screen: NSScreen) {
    let copy = DockWindow(panels: panels)
    let items = DockModel.items(settings: DockSettings(), urls: [], runningIDs: [], defaults: panels.defaults) { _ in [] }
    let tile = items.first { $0.kind == .windowPins }!
    copy.update(items: [tile], settings: DockSettings(), on: screen)
    let root = copy.contentView as! DockRootView
    root.layoutSubtreeIfNeeded()
    let icons = root.icons
    let point = icons.convert(NSPoint(x: icons.bounds.midX, y: icons.metrics.base / 2), to: nil)
    func event(_ type: NSEvent.EventType) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: copy.windowNumber,
                           context: nil, eventNumber: 0, clickCount: 1, pressure: 0)!
    }
    precondition(!copy.isVisible && icons.menu(for: event(.rightMouseDown))?.items.map(\.title) == [WindowPinDefaults.menuTitle])
    icons.mouseDown(with: event(.leftMouseDown))
    icons.mouseUp(with: event(.leftMouseUp))
}

@MainActor func exercise(_ domain: String) throws {
    guard AXIsProcessTrusted() else { print("No existing AX access. No prompt requested."); exit(2) }
    precondition(NSApplication.shared.activationPolicy() == .prohibited)
    print("Logical screens:", NSScreen.screens.map(\.frame.size))
    let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }!
    let defaults = UserDefaults(suiteName: domain)!
    precondition(defaults.persistentDomain(forName: domain)?.isEmpty != false)
    let privacy = PreviewPrivacy(defaults: defaults)
    let preferences = PreviewPreferences(defaults: defaults)
    precondition(!preferences.windowPinsEnabled)
    preferences.windowPinsEnabled = true
    let child = try Child()
    defer { child.stop() }
    // A prohibited process is deliberately not a regular, bundled application. Substitute only
    // fixture eligibility; preserve process equality, real AX ownership, membership and geometry.
    let access = WindowPinAccess(current: { app in
        app.pid == child.owner.pid && app.process == child.owner.process && app.process?.isTerminated == false &&
            app.process == NSRunningApplication(processIdentifier: app.pid) && app.process?.activationPolicy == .prohibited
    })
    let pins = WindowPinController(defaults: defaults, privacy: privacy, access: access,
                                   present: { $0.contentView?.layoutSubtreeIfNeeded() })
    let dock = DockController(realDock: RealDockWatcher(), defaults: defaults, privacy: privacy)
    let center = NotificationCenter()
    let shortcuts = DockEchoShortcuts(defaults: defaults, registrar: NoKeys(), notifications: center) { nil }
    let login = LoginItemSettings(service: LoginItemService(status: { .disabled },
        setEnabled: { _ in fatalError() }, openSettings: { fatalError() }))
    let settings = DockEchoSettings(controller: dock, previews: preferences, privacy: privacy,
        folders: FolderPreviewPreferences(defaults: defaults),
        system: SystemSettingsGroups(login: login, updates: ReleaseSettings(), shortcuts: shortcuts),
        setMoveEnabled: { _ in fatalError() })
    let delegate = AppDelegate(settings: settings, notifications: center, windowPins: pins, permissionState: { (true, false) })
    let menu = delegate.startCommands()
    defer { delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
    let command = menu.item(withTitle: WindowPinDefaults.menuTitle)!
    precondition(!command.isHidden && command.isEnabled && dock.panels.windowPins === pins)
    let context = WindowSearchContext(policy: privacy.policy(), destination: ScreenGeometry.displayKey(screen),
                                      panel: WindowPinPanel.placement(in: screen.visibleFrame, count: 2, editing: false)!)
    func current() -> [WindowInfo] {
        WindowSearchCatalog().read(child.owner, in: context, cancelled: { false }).map(\.window)
    }
    let original = current()
    precondition(original.map(\.title) == ["同名项目", "同名项目"])
    let a = original[0], b = original[1]
    let bounds = AX.frame(b.element)!
    precondition(!a.isSame(as: b) && AX.frame(a.element) == bounds)
    print("Two same-title, same-frame NSWindows; selected #2 by AX reference.")

    func loaded() -> WindowPinPanel {
        let panel = pins.panel!
        wait { panel.status.stringValue != "正在确认窗口…" }
        precondition(!panel.isVisible)
        return panel
    }

    func preview(_ target: WindowInfo, choose label: String) {
        let preview = PreviewPanel()
        let options = PreviewPinMenu(owner: child.owner, screen: screen, controller: pins) { info in
            guard info.isSame(as: target) else { return false }
            preview.content.clear()
            return true
        }
        let group = PreviewGroup(label: "本屏", windows: current())
        _ = preview.content.show(appName: child.owner.name, groups: [group], placeholder: NSImage(),
            available: NSSize(width: 480, height: 360), mode: .list, size: .medium, pinMenu: options)
        let tile = preview.diagnosticTiles.first { $0.info.isSame(as: target) }!
        let actions = tile.windowMenu()
        let item = actions.item(withTitle: label)!
        precondition(item.isEnabled && !preview.isVisible && actions.items.allSatisfy { !$0.title.contains("修改稿") })
        actions.performActionForItem(at: actions.index(of: item))
        precondition(preview.content.isEmpty)
    }

    func save(_ value: String) {
        let panel = loaded()
        let editor = panel.alias.currentEditor() as! NSTextView
        editor.insertText(value, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        key(panel, kVK_Return)
        wait { pins.panel == nil }
        precondition(panel.alias.stringValue.isEmpty)
    }

    // Put #1 first so both real entry points must honor keyboard selection of the second row.
    preview(a, choose: WindowPinDefaults.menuTitle)
    save("")
    preview(b, choose: WindowPinDefaults.menuTitle)
    save("修改稿")
    precondition(child.command("rename") == "done")
    let reordered = current()
    precondition(reordered[0].isSame(as: b) && reordered[0].title != b.title && reordered[0].isMinimized)
    preview(b, choose: "修改临时别名…")
    let editor = loaded()
    precondition(editor.alias.stringValue == "修改稿")
    try draw(editor.contentView!, "edit", dark: false)
    try draw(editor.contentView!, "edit", dark: true)
    let alias = "修改稿 · 设计评审与投放计划 · 本周需要确认的最后一轮修改"
    save(alias)
    precondition(pins.pins.entries.map(\.alias) == ["", alias])
    print("Preview menu pin and edit passed after title change, minimize and reverse AX order.")

    func selectSecond() -> WindowPinPanel {
        let panel = loaded()
        precondition(panel.rows.map(\.result.window.title) == ["同名项目", alias])
        precondition(panel.firstResponder === panel.table && panel.table.selectedRow == 0)
        key(panel, kVK_DownArrow)
        precondition(panel.table.selectedRow == 1 && panel.rows[1].result.window.isSame(as: b))
        return panel
    }

    func activate(_ list: WindowPinPanel, expected: String) {
        key(list, kVK_Return)
        wait { pins.panel == nil }
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        let events = child.command("events")
        print(events)
        precondition(events == expected && AX.bool(b.element, kAXMinimizedAttribute) == false)
        precondition(AX.frame(a.element) == bounds && AX.frame(b.element) == bounds)
    }

    clickCopy(dock.panels, on: screen)
    let copy = selectSecond()
    try draw(copy.contentView!, "list", dark: false)
    try draw(copy.contentView!, "list", dark: true)
    let expected = "front=true;raise[2];main[2]=true;focus[2]=true"
    activate(copy, expected: "minimized[2]=false;" + expected)
    print("Copy: only #2 restored, both frames unchanged.")
    preferences.windowPinsOnCopies = false
    menu.performActionForItem(at: menu.index(of: command))
    activate(selectSecond(), expected: expected)
    print("Menu bar with copy launcher hidden: only #2, both frames unchanged.")
    menu.performActionForItem(at: menu.index(of: command))
    let stale = selectSecond()
    precondition(child.command("replace") == "done")
    let replacement = current()[0]
    precondition(!replacement.isSame(as: b) && replacement.title == reordered[0].title && AX.frame(replacement.element) == bounds)
    key(stale, kVK_Return)
    let rejected = loaded()
    precondition(rejected.status.stringValue.contains("关闭") && rejected.rows.isEmpty)
    precondition(child.command("events").isEmpty && pins.pins.entries.count == 1)
    print("Reopened same title and frame as #3: no action; stale selection rejected.")
    pins.dismiss()
    preview(a, choose: "取消固定")
    precondition(pins.pins.entries.isEmpty)
    preview(replacement, choose: WindowPinDefaults.menuTitle)
    save("仅本次")
    precondition(pins.pins.entries.count == 1)
    try drawSettings(preferences)
    delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
    precondition(pins.pins.entries.isEmpty && !NSApp.windows.contains(where: \.isVisible))
    precondition(defaults.synchronize())
    print("PASS: unpin and shutdown checks; no ordered windows or captured screen.")
}

// check.sh waits for the entire first process to exit before opening its isolated defaults.
@MainActor func reopen(_ domain: String) {
    precondition(NSApplication.shared.activationPolicy() == .prohibited)
    let defaults = UserDefaults(suiteName: domain)!
    defer { defaults.removePersistentDomain(forName: domain) }
    let fresh = WindowPinController(defaults: defaults, privacy: PreviewPrivacy(defaults: defaults))
    precondition(fresh.pins.entries.isEmpty && defaults.windowPinsEnabled && !defaults.windowPinsOnCopies)
    precondition(Set(defaults.persistentDomain(forName: domain)!.keys) == [WindowPinDefaults.enabled, WindowPinDefaults.onCopies])
    print("PASS: new process reads only two switches, no window pins or aliases.")
}

setbuf(stdout, nil)
precondition(CommandLine.arguments.count == 3)
let domain = "DockEcho.PinReceiver." + UUID(uuidString: CommandLine.arguments[2])!.uuidString
try MainActor.assumeIsolated {
    switch CommandLine.arguments[1] {
    case "exercise": try exercise(domain)
    case "reopen": reopen(domain)
    default: fatalError("Expected exercise or reopen")
    }
}
