import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Combine
import SwiftUI

@MainActor
final class Recorder: ShortcutRegistrar {
    var trigger: (() -> Void)?
    func register(_ key: ShortcutKey, onPress: @escaping () -> Void) throws -> AnyCancellable {
        trigger = onPress
        return AnyCancellable { [weak self] in self?.trigger = nil }
    }
}

final class Child {
    let task = Process(), input = Pipe(), output = Pipe()
    let app: WindowSearchApp

    init(_ name: String) throws {
        let binary = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("Receiver")
        task.executableURL = binary
        task.standardInput = input
        task.standardOutput = output
        try task.run()
        let pid = task.processIdentifier
        let ready = String(decoding: output.fileHandleForReading.availableData, as: UTF8.self)
        precondition(ready == "ready=\(pid)\n" && task.isRunning)
        let process = NSRunningApplication(processIdentifier: pid)!
        precondition(process.activationPolicy == .prohibited && !process.isActive && !process.isHidden)
        app = WindowSearchApp(pid: pid, bundleID: "org.sample.\(name)", name: name, process: process)
    }

    func closeSecond() {
        input.fileHandleForWriting.write(Data("close\n".utf8))
        let received = String(decoding: output.fileHandleForReading.availableData, as: UTF8.self)
        precondition(received == "closed\n", received)
    }

    func finish() -> String {
        input.fileHandleForWriting.closeFile()
        task.waitUntilExit()
        precondition(task.terminationStatus == 0)
        return String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    }
}

@MainActor func waitUntil(_ test: () -> Bool) {
    let end = Date().addingTimeInterval(3)
    while !test() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    precondition(test())
}

@MainActor func key(_ panel: WindowSearchPanel, _ code: Int) {
    let character = [kVK_DownArrow: NSDownArrowFunctionKey, kVK_Return: 13, kVK_Escape: 27][code]!
    let text = String(UnicodeScalar(character)!)
    let flags: NSEvent.ModifierFlags = character > 255 ? [.function, .numericPad] : []
    panel.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
        timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: text,
        charactersIgnoringModifiers: text, isARepeat: false, keyCode: UInt16(code))!)
}

/// AppKit draws the owned view to memory, with no screen capture or desktop backdrop.
@MainActor func capture(_ view: NSView, _ name: String) throws {
    precondition(view.window?.isVisible == false)
    view.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
    view.cacheDisplay(in: view.bounds, to: rep)
    let out = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
    try rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name + ".png"))
    print(name, rep.pixelsWide, rep.pixelsHigh)
}

@MainActor func captureSettings(_ groups: SystemSettingsGroups, _ defaults: UserDefaults) throws {
    for dark in [false, true] {
        let page = NSHostingView(rootView: groups
            .frame(width: dark ? 360 : 484).padding(20).background(Color(nsColor: .windowBackgroundColor))
            .defaultAppStorage(defaults).environment(\.colorScheme, dark ? .dark : .light))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: page.fittingSize),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = page
        try capture(page, dark ? "settings-dark" : "settings-light")
    }
}

@MainActor func exercise() throws {
    guard AXIsProcessTrusted() else {
        print("No existing AX access; no request was made.")
        exit(2)
    }
    precondition(NSApplication.shared.activationPolicy() == .prohibited)
    let suite = "DockEcho.WindowSearch." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(true, forKey: WindowSearchDefaults.enabled)
    let a = try Child("甲"), b = try Child("乙")
    let privacy = PreviewPrivacy(defaults: defaults)
    let search = WindowSearchController(defaults: defaults, privacy: privacy,
        applications: { _ in [a.app, b.app] }, hasAccess: { AXIsProcessTrusted() },
        present: { $0.contentView?.layoutSubtreeIfNeeded() },
        explainAccess: { fatalError("unexpected permissions request") })
    let center = NotificationCenter()
    let registrar = Recorder()
    let manager = DockEchoShortcuts(defaults: defaults, registrar: registrar, notifications: center) { CGMainDisplayID() }
    let login = LoginItemSettings(service: LoginItemService(status: { .disabled },
        setEnabled: { _ in fatalError() }, openSettings: { fatalError() }))
    let settings = DockEchoSettings(controller: DockController(realDock: RealDockWatcher(), defaults: defaults, privacy: privacy),
        previews: PreviewPreferences(defaults: defaults), privacy: privacy, folders: FolderPreviewPreferences(defaults: defaults),
        system: SystemSettingsGroups(login: login, updates: ReleaseSettings(), shortcuts: manager),
        setMoveEnabled: { _ in fatalError() })
    let host = AppDelegate(settings: settings, notifications: center, windowSearch: search, permissionState: { (true, false) })
    let menu = host.startCommands()
    defer { host.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
    let item = menu.item(withTitle: WindowSearchDefaults.menuTitle)!
    precondition(!item.isHidden && registrar.trigger == nil)
    let previous = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled],
                            backing: .buffered, defer: true)
    let text = NSTextField(string: "原输入框")
    previous.contentView = text
    precondition(previous.makeFirstResponder(text))
    let editor = previous.firstResponder

    func panelFor(_ name: String) -> WindowSearchPanel {
        let panel = search.panel!
        waitUntil { !panel.loading }
        precondition(!panel.isVisible)
        precondition(panel.localOnly.state == .off && panel.minimizedOnly.state == .off)
        let field = panel.query.currentEditor() as! NSTextView
        field.insertText("\(name) 同名", replacementRange: NSRange(location: 0, length: 0))
        precondition(panel.table.numberOfRows == 2 && panel.table.selectedRow == 0)
        key(panel, kVK_DownArrow)
        precondition(panel.table.selectedRow == 1)
        return panel
    }

    precondition(NSApp.sendAction(item.action!, to: item.target, from: item))
    let original = panelFor("乙")
    let results = original.all.filter { $0.app.pid == b.app.pid }
    precondition(original.all.count == 4 && original.all.allSatisfy { $0.window.windowID == 0 })
    precondition(results.map(\.window.isMinimized) == [false, true])
    let target = results[1].window
    let bounds = AX.frame(target.element)!
    original.appearance = NSAppearance(named: .aqua)
    try capture(original.contentView!, "receiver-light")
    original.minimizedOnly.performClick(nil)
    precondition(original.table.numberOfRows == 1 && original.table.selectedRow == 0)
    original.minimizedOnly.performClick(nil)
    precondition(original.table.numberOfRows == 2 && original.table.selectedRow == 1)
    original.minimizedOnly.performClick(nil)
    key(original, kVK_Escape)
    precondition(search.panel == nil && editor === previous.firstResponder && original.all.isEmpty)
    print("Menu: 2 isolated processes, 4 same-title NSWindows; Escape cleared panel; original offscreen editor retained.")

    manager.beginRecording(.openWindowSearch)
    manager.finishRecording(ShortcutKey(code: UInt16(kVK_ANSI_J), flags: [.option, .control]))
    registrar.trigger!()
    let stale = panelFor("甲")
    a.closeSecond()
    key(stale, kVK_Return)
    waitUntil { search.panel == nil }
    print("Shortcut: selected 甲/2 closed before Return.")
    registrar.trigger!()
    let chosen = panelFor("乙")
    precondition(a.task.isRunning && b.task.isRunning)
    chosen.localOnly.performClick(nil)
    precondition(chosen.table.numberOfRows == 2 && chosen.table.selectedRow == 1)
    chosen.minimizedOnly.performClick(nil)
    precondition(chosen.table.numberOfRows == 1 && chosen.table.selectedRow == 0)
    print("Filters: menu retained selection on clear; reopened unchecked; local + minimized narrowed 乙 to one.")
    chosen.appearance = NSAppearance(named: .darkAqua)
    try capture(chosen.contentView!, "receiver-dark")
    key(chosen, kVK_Return)
    waitUntil { search.panel == nil }
    RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    let restored = AX.bool(target.element, kAXMinimizedAttribute) == false
    let unchanged = AX.frame(target.element) == bounds
    let logA = a.finish(), logB = b.finish()
    print("甲:", logA.debugDescription, "乙:", logB.debugDescription, "restored:", restored, "unchanged:", unchanged)
    precondition(logA.isEmpty && logB.split(separator: "\n") == [
        "minimized[2]=false", "front=true", "raise[2]", "main[2]=true", "focus[2]=true"
    ] && restored && unchanged)
    try captureSettings(settings.system, defaults)
    precondition(!NSApp.windows.contains(where: \.isVisible))
    print("PASS: native AX delivery to 乙/2 only, no frame change. Receiver intercepts desktop effects.")
}

setbuf(stdout, nil)
try MainActor.assumeIsolated { try exercise() }
