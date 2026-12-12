import AppKit
import SwiftUI

let directory = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
struct Failure: Error { let reason: String }

func check(_ ok: @autoclosure () -> Bool, _ reason: String) throws {
    guard ok() else { throw Failure(reason: reason) }
    print("PASS:", reason)
}

final class Child {
    let process = Process(), input = Pipe(), output = Pipe()
    var pid: pid_t { process.processIdentifier }
    init() throws {
        process.executableURL = directory.appendingPathComponent("Receiver")
        process.standardInput = input
        process.standardOutput = output
        try process.run()
    }
    func read() -> String {
        String(decoding: output.fileHandleForReading.availableData, as: UTF8.self)
            .trimmingCharacters(in: .newlines)
    }
    func query(_ command: String) -> String {
        input.fileHandleForWriting.write(Data((command + "\n").utf8))
        return read()
    }
    func set(_ state: String) { precondition(query(state) == "ok") }
    func stop() {
        input.fileHandleForWriting.closeFile()
        process.waitUntilExit()
        precondition(process.terminationStatus == 0)
    }
}

@MainActor func render(_ view: NSView, name: String) throws {
    precondition(view.window?.isVisible == false)
    view.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    view.layoutSubtreeIfNeeded()
    let image = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
    view.cacheDisplay(in: view.bounds, to: image)
    let png = image.representation(using: .png, properties: [:])!
    try png.write(to: directory.appendingPathComponent(name + ".png"))
    print("AppKit:", name, image.pixelsWide, image.pixelsHigh)
}

@MainActor func settings(_ prefs: PreviewPreferences, dark: Bool) throws {
    let page = NSHostingView(rootView: PreviewSettingsPage(preferences: prefs)
        .frame(width: dark ? 340 : 500).padding(20).background(Color(nsColor: .windowBackgroundColor))
        .environment(\.colorScheme, dark ? .dark : .light))
    let window = NSWindow(contentRect: NSRect(origin: .zero, size: page.fittingSize),
                          styleMask: .borderless, backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.contentView = page
    try render(page, name: dark ? "settings-dark" : "settings-light")
}

@MainActor func exercise() throws {
    try check(NSApplication.shared.activationPolicy() == .prohibited && AXIsProcessTrusted(),
              "nonactivating host; AX already allowed, no prompt")
    let physical = MoveDisplay.connected()
    guard let screen = physical.first, screen.frame.width >= 1400, screen.frame.height >= 800 else {
        throw Failure(reason: "primary display needs at least 1400 × 800 points")
    }
    print("Physical screens:", physical.count, "primary:", screen.frame, "visible:", screen.visible)
    let child = try Child()
    defer { child.stop() }
    try check(child.read() == "ready", "isolated receiver ready")
    let app = NSRunningApplication(processIdentifier: child.pid)!
    try check(app.activationPolicy == .prohibited && !app.isActive, "receiver cannot take focus")
    let elements = AX.windows(of: child.pid)
    try check(elements.count == 3, "three real AX members of this process only")
    let windows = elements.map { element in
        WindowInfo(element: element, windowID: AX.windowID(element), pid: child.pid,
                   title: AX.string(element, kAXTitleAttribute) ?? "", isMinimized: false)
    }
    let ids = Set(windows.map(\.windowID))
    try check(ids.count == 3 && !ids.contains(0) && Set(windows.map(\.title)) == ["同名样本"],
              "three different IDs, identical titles")
    try check(WindowPairAccess().focused(child.pid) == elements[1], "AX focus supplied by receiver = second window")
    let suite = "DockEcho.WindowPair.Receiver." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let preferences = PreviewPreferences(defaults: defaults)
    let privacy = PreviewPrivacy(defaults: defaults)
    let work = PreviewWork(privacy: privacy)
    let panel = PreviewPanel()
    work.clearPanel = { panel.content.clear() }
    let pairs = WindowPairController(preferences: preferences, privacy: privacy)
    let owner = WindowSearchApp(pid: child.pid, bundleID: "sample.receiver", name: "隔离样本", process: app)
    // A never-ordered, prohibited receiver is not a regular foreground app. Confine
    // those substitutions to its PID, process and IDs. AX validation/writes are real.
    pairs.frontmost = { owner }
    pairs.access.current = { $0.pid == child.pid && $0.process == app && !app.isTerminated }
    let first = MoveTarget(element: elements[0], pid: child.pid, windowID: windows[0].windowID)
    try check(!pairs.access.onDesktop(first), "unmodified on-desktop test rejects unordered fixture")
    pairs.access.onDesktop = { $0.pid == child.pid && ids.contains($0.windowID) }
    pairs.idle = { true }
    var notices = [MoveUndoPanel]()
    pairs.present = { notices.append($0) }

    func confirm(_ expected: [CGRect]) throws {
        let actual = elements.compactMap(AX.frame)
        print("AX:", actual)
        try check(actual == expected, "AX readback for selected, current, peer")
        let cocoa = expected.map { ScreenGeometry.cocoa(fromQuartz: $0) }
        let receiver = child.query("frames")
        let reported = receiver.components(separatedBy: "|").map(NSRectFromString)
        try check(reported == cocoa, "receiver NSWindow.frame: " + receiver)
    }

    var dismissals = 0
    func menu(_ index: Int, mode: PreviewMode = .list) -> NSMenu {
        work.cancelAll()
        let current = work.isCurrent()
        let prepare = pairs.menu(for: owner, on: screen.id, key: screen.key) { info in
            guard current(), info.isSame(as: windows[index]) else { return false }
            dismissals += 1
            work.hideNow()
            return true
        }
        let size = panel.content.show(appName: "隔离样本", groups: [.init(label: "本屏", windows: windows)],
            placeholder: NSImage(), available: NSSize(width: 860, height: 600), mode: mode,
            size: .medium, preparePair: prepare)
        panel.setFrame(NSRect(origin: .zero, size: size), display: false)
        panel.content.layoutSubtreeIfNeeded()
        let tile = panel.diagnosticTiles[index]
        let position = tile.convert(NSPoint(x: tile.bounds.midX, y: tile.bounds.midY), to: nil)
        precondition(panel.content.hitTest(position) === tile)
        let event = NSEvent.mouseEvent(with: .rightMouseDown, location: position, modifierFlags: [],
            timestamp: 0, windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)!
        return tile.menu(for: event)!
    }

    let title = PreviewDefaults.pairMenuTitle
    func choose(_ menu: NSMenu, _ reason: String) throws {
        let old = dismissals
        try check(menu.item(withTitle: title)?.isEnabled == true, reason + ": enabled")
        menu.performActionForItem(at: menu.indexOfItem(withTitle: title))
        let deadline = Date().addingTimeInterval(5)
        while pairs.busy && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        try check(!pairs.busy && panel.content.isEmpty && dismissals == old + 1,
                  reason + ": one native menu action, one dismissal")
    }

    let before = elements.compactMap(AX.frame)
    try confirm(before)
    let disabled = menu(0)
    try check(disabled.item(withTitle: title) == nil &&
              disabled.item(withTitle: "在本屏左侧平铺")?.isEnabled == true &&
              disabled.item(withTitle: "在本屏右侧平铺")?.isEnabled == true, "opt-in; both original actions intact")
    preferences.pairEnabled = true
    try settings(preferences, dark: false)
    let counts = child.query("writes")
    try check(menu(1).item(withTitle: title)?.isEnabled == false, "same focused window disabled")
    try check(menu(2).item(withTitle: title)?.isEnabled == false, "nonresizable peer disabled")
    for state in ["dialog", "minimized", "fullscreen", "missing"] {
        child.set(state)
        switch state {
        case "dialog": try check(AX.string(elements[0], kAXSubroleAttribute) == kAXDialogSubrole, "AXDialog")
        case "minimized": try check(AX.bool(elements[0], kAXMinimizedAttribute) == true, "AXMinimized")
        case "fullscreen": try check(AX.bool(elements[0], "AXFullScreen") == true, "AXFullScreen")
        default: try check(!AX.windows(of: child.pid).contains(elements[0]), "original AX member absent")
        }
        try check(menu(0).item(withTitle: title)?.isEnabled == false, "receiver guard: " + state)
        child.set("normal")
    }
    // Synthetic two-display geometry only. No display configuration or real frames change.
    let regions = screen.frame.divided(atDistance: 700, from: .minXEdge)
    pairs.displays = {
        [MoveDisplay(id: screen.id, key: screen.key, frame: regions.slice, visible: regions.slice),
         MoveDisplay(id: screen.id + 1, key: "sample.neighbor", frame: regions.remainder, visible: regions.remainder)]
    }
    try check(menu(0).item(withTitle: title)?.isEnabled == false, "simulated two displays: no cross-screen pairing")
    pairs.displays = MoveDisplay.connected
    let stale = menu(0)
    child.set("focus")
    try choose(stale, "focus moved after opening menu")
    try check(notices.count == 1, "focus drift reported")
    child.set("normal")
    let protected = menu(0)
    panel.content.menuWillOpen(protected)
    privacy.presentationProtected = true
    privacy.presentationProtected = false
    try check(protected.items.isEmpty && panel.content.isEmpty, "presentation clears menu and preview")
    try check(child.query("writes") == counts, "all negative cases above made zero frame writes")
    try confirm(before)

    // Independent expected geometry; never accept a tolerance on either side.
    var usable = screen.visible
    usable.size.height -= 1
    let (left, right) = usable.divided(atDistance: floor(usable.width / 2), from: .minXEdge)
    try choose(menu(0, mode: .thumbnails), "thumbnail default right")
    try confirm([right, left, before[2]])
    preferences.pairSide = .left
    try settings(preferences, dark: true)
    try choose(menu(0), "list switched left")
    try confirm([left, right, before[2]])
    try check(notices.count == 1, "successful placements showed no error")
    let writes = child.query("writes")
    let calls = writes.split(separator: "|").compactMap { Int($0) }
    try check(calls.count == 3 && calls[0] > 0 && calls[1] > 0 && calls[2] == 0,
              "peer untouched; receiver frame setter counts " + writes)

    preferences.pairSide = .right
    let rejected = menu(0)
    child.set("reject")
    try choose(rejected, "receiver ignores second window write")
    try confirm([left, right, before[2]])
    try check(notices.count == 2, "failed operation reported")
    try render(notices[1].contentView!, name: "restored")
    child.set("normal")
    let retry = menu(0)
    child.set("blockedReturn")
    try choose(retry, "receiver also refuses rollback of first window")
    try confirm([right, right, before[2]])
    try check(notices.count == 3, "partial recovery reported")
    let partial = notices[2]
    partial.appearance = NSAppearance(named: .darkAqua)
    try render(partial.contentView!, name: "incomplete-dark")
    func labels(_ view: NSView) -> [String] {
        if let field = view as? NSTextField { return [field.stringValue] }
        return view.subviews.flatMap(labels)
    }
    try check(labels(notices[1].contentView!).contains("已恢复本次改动的窗口") &&
              labels(partial.contentView!).contains("并排失败，未能完整恢复"), "accurate recovery messages")
    try check(!app.isActive && !NSApp.isActive && !NSApp.windows.contains(where: \.isVisible),
              "no visible host windows or activation")
}

setbuf(stdout, nil)
do { try MainActor.assumeIsolated { try exercise() } }
catch { print(error); exit(1) }
