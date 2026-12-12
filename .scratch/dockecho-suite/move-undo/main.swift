import AppKit
import ApplicationServices
import Combine
import SwiftUI

@MainActor final class NoHotkeys: ShortcutRegistrar {
    func register(_ key: ShortcutKey, onPress: @escaping () -> Void) throws -> AnyCancellable {
        fatalError("unexpected registration")
    }
}

@MainActor func capture(_ view: NSView, _ name: String) throws {
    precondition(view.window?.isVisible == false)
    view.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.08))
    view.layoutSubtreeIfNeeded()
    let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
    view.cacheDisplay(in: view.bounds, to: rep)
    let out = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
    try rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name + ".png"))
    print("AppKit:", name, rep.pixelsWide, rep.pixelsHigh)
}

@MainActor func render(_ settings: DockEchoSettings, defaults: UserDefaults) throws {
    for dark in [false, true] {
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let suffix = dark ? "-dark" : "-light"
        let page = NSHostingView(rootView: GeneralSettingsPage(settings: settings)
            .frame(width: dark ? 360 : 484).padding(20).background(Color(nsColor: .windowBackgroundColor))
            .defaultAppStorage(defaults).environment(\.colorScheme, dark ? .dark : .light))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: page.fittingSize),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = appearance
        window.contentView = page
        try capture(page, "settings" + suffix)
        for (label, state) in [("expired", MoveUndo.Notice.expired), ("invalid-window", .invalidWindow),
                               ("invalid-screen", .invalidDisplay), ("rejected", .rejected)] {
            let panel = MoveUndoPanel(notice: state) { _ in fatalError() }
            panel.appearance = appearance
            try capture(panel.contentView!, label + suffix)
        }
    }
}

@MainActor func renderNotice(_ panel: MoveUndoPanel, name: String) throws {
    for dark in [false, true] {
        panel.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        try capture(panel.contentView!, name + (dark ? "-dark" : "-light"))
    }
}

struct Failure: Error { let reason: String }

func check(_ condition: @autoclosure () -> Bool, _ reason: String) throws {
    guard condition() else { throw Failure(reason: reason) }
    print("PASS:", reason)
}

final class Screen: NSScreen {
    let snapshot: MoveDisplay
    init(_ snapshot: MoveDisplay) { self.snapshot = snapshot; super.init() }
    override var deviceDescription: [NSDeviceDescriptionKey: Any] {
        [NSDeviceDescriptionKey("NSScreenNumber"): NSNumber(value: snapshot.id)]
    }
    override var frame: NSRect { ScreenGeometry.cocoa(fromQuartz: snapshot.frame) }
    override var visibleFrame: NSRect { ScreenGeometry.cocoa(fromQuartz: snapshot.visible) }
}

final class Child {
    let task = Process(), input = Pipe(), output = Pipe()
    var pid: pid_t { task.processIdentifier }

    init() throws {
        task.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
            .deletingLastPathComponent().appendingPathComponent("Receiver")
        task.standardInput = input
        task.standardOutput = output
        try task.run()
        let response = read()
        try check(response == "ready" && NSRunningApplication(processIdentifier: pid)?.activationPolicy == .prohibited,
                  "independent prohibited receiver; two offscreen windows")
    }

    func read() -> String {
        String(decoding: output.fileHandleForReading.availableData, as: UTF8.self)
            .trimmingCharacters(in: .newlines)
    }

    func send(_ line: String) { input.fileHandleForWriting.write(Data((line + "\n").utf8)) }

    func confirm(_ first: CGRect, _ second: CGRect) throws {
        send("frames")
        let response = read()
        let expected = [first, second].map { NSStringFromRect(ScreenGeometry.cocoa(fromQuartz: $0)) }.joined(separator: "|")
        try check(response == expected, "independent NSWindow.frame readback: " + response)
    }

    func stop() {
        input.fileHandleForWriting.closeFile()
        task.waitUntilExit()
        precondition(task.terminationStatus == 0 && output.fileHandleForReading.readDataToEndOfFile().isEmpty)
    }
}

@MainActor func wait(_ reason: String, _ condition: () -> Bool) throws {
    let end = Date().addingTimeInterval(2)
    while !condition() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    try check(condition(), reason)
}

@MainActor func exercise() throws {
    try check(NSApplication.shared.activationPolicy() == .prohibited && AXIsProcessTrusted(),
              "no activation or permission prompt; AX already trusted")
    print("Physical:", NSScreen.screens.map(\.frame))
    guard let primary = NSScreen.screens.first, primary.frame.width >= 1650, primary.frame.height >= 850 else {
        throw Failure(reason: "need at least 1650 x 850 points for this two-region simulation")
    }
    let suite = "DockEcho.MoveUndo." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let source = Screen(MoveDisplay(id: 1, key: "sample.left",
        frame: CGRect(x: 0, y: 0, width: 1000, height: primary.frame.height),
        visible: CGRect(x: 0, y: 40, width: 1000, height: primary.frame.height - 100)))
    let destination = Screen(MoveDisplay(id: 2, key: "sample.right",
        frame: CGRect(x: 1030, y: 120, width: 600, height: 520),
        visible: CGRect(x: 1050, y: 145, width: 530, height: 400)))
    let screens = [source, destination]
    let privacy = PreviewPrivacy(defaults: defaults) { _ in
        screens.map { PreviewPrivacyDisplay(id: $0.snapshot.key, name: "示例", frame: $0.frame) }
    }
    let undo = MoveUndo(defaults: defaults, privacy: privacy, displays: { screens.map(\.snapshot) }, idle: { true })
    let center = NotificationCenter()
    let keys = DockEchoShortcuts(defaults: defaults, registrar: NoHotkeys(), notifications: center) { nil }
    let login = LoginItemSettings(service: LoginItemService(status: { .disabled },
        setEnabled: { _ in fatalError() }, openSettings: { fatalError() }))
    let settings = DockEchoSettings(controller: DockController(realDock: RealDockWatcher(), defaults: defaults, privacy: privacy),
        previews: PreviewPreferences(defaults: defaults), privacy: privacy, folders: FolderPreviewPreferences(defaults: defaults),
        system: SystemSettingsGroups(login: login, updates: ReleaseSettings(), shortcuts: keys),
        setMoveEnabled: { _ in fatalError() })
    try render(settings, defaults: defaults)
    var panel: MoveUndoPanel?
    var offered = [UInt64]()
    let host = AppDelegate(settings: settings, notifications: center, moveUndo: undo, presentMoveNotice: { shown in
        precondition(!shown.canBecomeKey && !shown.canBecomeMain && !shown.isVisible)
        panel = shown
        if case .available(let id) = undo.notice { offered.append(id) }
    }, permissionState: { (true, false) })
    let menu = host.startCommands()
    defer { host.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
    let child = try Child()
    defer { child.stop() }
    try check(MoveUndo.current === undo && menu.item(withTitle: MoveNoticeLayout.menuTitle) == nil, "empty shared undo")

    let elements = AX.windows(of: child.pid)
    try check(elements.count == 2, "read only controlled process")
    let el = elements[0], fixed = elements[1]
    let original = AX.frame(el)!, other = AX.frame(fixed)!
    func info(_ el: AXUIElement) -> WindowInfo {
        WindowInfo(element: el, windowID: AX.windowID(el), pid: child.pid, title: "", isMinimized: false)
    }
    func preview(_ element: AXUIElement, to screen: Screen) {
        WindowActions.move(info(element), onto: screen, request: MoveUndo.request(for: screen), screens: screens)
    }
    func copy(to screen: Screen) throws {
        var placed = false
        WindowMover.place(pid: child.pid, on: screen, request: MoveUndo.request(for: screen)) { placed = $0 == .placed }
        try wait("copy returned placed") { placed }
        try check(child.read() == "main 1\nraise 1", "only copy's original raise/main on first window")
    }
    print("Simulation:", screens.map { $0.snapshot.visible })
    print("Source AX:", original, "full screen:", AX.bool(el, "AXFullScreen") as Any,
          "size settable:", AX.isSettable(el, kAXSizeAttribute), AX.isSettable(fixed, kAXSizeAttribute))
    try check(AX.isSettable(el, kAXSizeAttribute) && !AX.isSettable(fixed, kAXSizeAttribute), "resizable and fixed targets")
    preview(el, to: source)
    try check(AX.frame(el) == original && offered.isEmpty, "same display ignored")
    preview(el, to: destination)
    let moved = AX.frame(el)!
    print("Preview AX:", moved)
    try child.confirm(moved, other)
    try check(moved.origin != original.origin && moved.size != original.size, "actual AX position and size changed")
    try wait("preview offered undo") { offered.count == 1 }
    try renderNotice(panel!, name: "offer")
    try check(panel?.button?.acceptsFirstMouse(for: nil) == true, "non-activating button")
    panel?.button?.performClick(nil)
    try wait("preview restored") { undo.notice == .restored }
    try check(AX.frame(el) == original && AX.frame(fixed) == other, "exact frame restored; peer unchanged")
    try renderNotice(panel!, name: "restored")
    print("Restored AX:", AX.frame(el)!)
    try child.confirm(original, other)
    try copy(to: destination)
    try wait("copy offered undo") { offered.count == 2 }
    let placed = AX.frame(el)!
    print("Copy AX:", placed)
    try child.confirm(placed, other)
    try check(placed.origin != original.origin && placed.size != original.size, "copy shrank and moved controlled window")
    try copy(to: destination)
    try check(offered.count == 2 && undo.notice == .available(offered[1]), "raise only retained existing offer")
    let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .option],
        timestamp: 0, windowNumber: 0, context: nil, characters: "z", charactersIgnoringModifiers: "z",
        isARepeat: false, keyCode: 6)!
    try check(menu.performKeyEquivalent(with: key), "native menu equivalent, local event only")
    try wait("copy restored") { undo.notice == .restored }
    try check(AX.frame(el) == original && AX.frame(fixed) == other, "copy restored exact original")
    try child.confirm(original, other)
    preview(fixed, to: destination)
    try wait("fixed-size window reported its real geometry") { offered.count == 3 }
    try check(AX.frame(fixed)?.size == other.size, "fixed target refused shrink")
    panel?.button?.performClick(nil)
    try wait("position-only undo") { undo.notice == .restored }
    try check(AX.frame(fixed) == other, "fixed-size window restored")
    try child.confirm(original, other)
    try check(!NSApp.isActive && !NSApp.windows.contains(where: \.isVisible), "no visible windows or focus requests")
}

setbuf(stdout, nil)
do { try MainActor.assumeIsolated { try exercise() } }
catch { print(error); exit(1) }
