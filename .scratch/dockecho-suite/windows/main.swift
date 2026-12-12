import AppKit

// From the checkout root, with Accessibility access, on a display at least 1024 pt wide:
// mkdir -p .build
// In bash: source .scratch/swift-sources.sh
// swiftc -swift-version 5 -target "$(uname -m)-apple-macosx12.3" -whole-module-optimization "${dockecho_sources[@]}" .scratch/dockecho-suite/windows/main.swift -o .build/action-check
// .build/action-check
// The only windows manipulated are ours, in an isolated child because AX can't inspect itself.
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
if CommandLine.arguments.last == "--fixture" {
    let windows = (1...3).map { n in
        var style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable]
        if n < 3 { style.insert(.resizable) }
        let frame = NSRect(x: 30 * n, y: 40 * n, width: 340, height: 200)
        let window = NSWindow(contentRect: frame, styleMask: style, backing: .buffered, defer: false)
        window.title = "DockEcho Action Test \(n)"
        window.isReleasedWhenClosed = false
        window.orderBack(nil)
        return window
    }
    // A fallback if the controller was interrupted before it could tear down its fixture.
    DispatchQueue.main.asyncAfter(deadline: .now() + 30) { app.terminate(nil) }
    withExtendedLifetime(windows) { app.run() }
    exit(0)
}

// Give the fixture a stale display reference without changing the Mac's display configuration.
final class DisconnectedScreen: NSScreen {
    override var deviceDescription: [NSDeviceDescriptionKey: Any] {
        [NSDeviceDescriptionKey("NSScreenNumber"): NSNumber(value: CGDirectDisplayID.max)]
    }

    override var visibleFrame: NSRect { NSRect(x: -1200, y: -60, width: 1200, height: 760) }
}

struct Failure: Error { let reason: String }

func check(_ condition: @autoclosure () -> Bool, _ reason: String) throws {
    guard condition() else { throw Failure(reason: reason) }
    print("OK", reason)
}

func eventually(_ condition: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(3)
    while !condition() && deadline.timeIntervalSinceNow > 0 {
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
    }
    return condition()
}

func run() throws {
    guard AXIsProcessTrusted(), let screen = NSScreen.screens.first else {
        throw Failure(reason: "Accessibility and a display are required")
    }
    let fixture = Process()
    fixture.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
    fixture.arguments = ["--fixture"]
    try fixture.run()
    defer { if fixture.isRunning { fixture.terminate() } }
    var windows = [WindowInfo]()
    try check(eventually {
        guard fixture.isRunning, let target = NSRunningApplication(processIdentifier: fixture.processIdentifier) else {
            return false
        }
        windows = WindowList.windows(of: target).sorted { $0.title < $1.title }
        return windows.map(\.title) == (1...3).map { "DockEcho Action Test \($0)" }
    }, "three isolated windows")
    let first = windows[0], fixed = windows[2]
    let owner = AXUIElementCreateApplication(first.pid)
    func focusedIndex() -> Int {
        guard AX.bool(owner, kAXFrontmostAttribute) == true,
              let focused = AX.element(owner, kAXFocusedWindowAttribute) else { return -1 }
        return windows.firstIndex { CFEqual($0.element, focused) } ?? -1
    }
    guard let start = AX.frame(first.element) else { throw Failure(reason: "missing window frame") }
    print("displays", NSScreen.screens.count, "visible (Cocoa)", screen.visibleFrame, "initial (AX)", start)
    WindowActions.focus(first)
    try check(eventually { AX.bool(first.element, kAXMainAttribute) == true && focusedIndex() == 0 }
              && AX.frame(first.element) == start,
              "focus on original display preserves frame")
    try check(WindowActions.minimize(first) && eventually { AX.bool(first.element, kAXMinimizedAttribute) == true },
              "minimize")
    try check(WindowActions.restore(first) && eventually { AX.bool(first.element, kAXMinimizedAttribute) == false },
              "restore")

    for layout in [WindowLayout.left, .right, .maximize] {
        try check(WindowActions.arrange(first, to: layout, on: screen), "apply \(layout)")
        let target = ScreenGeometry.quartz(fromCocoa: layout.frame(in: screen.visibleFrame))
        try check(eventually {
            guard let frame = AX.frame(first.element) else { return false }
            // AppKit on macOS 26 caps AX heights at the visible frame minus one point.
            return frame.origin == target.origin && frame.width == target.width
                && (0...1).contains(target.height - frame.height)
        }, "actual \(layout) frame")
        print("expected (AX)", target, "actual", AX.frame(first.element) as Any)
    }
    let before = AX.frame(fixed.element)
    try check(!WindowActions.arrange(fixed, to: .maximize, on: screen) && AX.frame(fixed.element) == before,
              "leave fixed-size window alone")

    RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    try check(focusedIndex() == 0, "initial focus on window 0")
    WindowActions.focus(windows[1])
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    try check(AX.bool(windows[1].element, kAXMainAttribute) == true && focusedIndex() == 1, "first selection: 1")
    WindowActions.focus(first)
    let deadline = Date().addingTimeInterval(0.2)
    var history = [Int]()
    var focusedHistory = [Int]()
    while deadline.timeIntervalSinceNow > 0 {
        let index = windows.firstIndex { AX.bool($0.element, kAXMainAttribute) == true } ?? -1
        if history.last != index { history.append(index) }
        let focused = focusedIndex()
        if focusedHistory.last != focused { focusedHistory.append(focused) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
    }
    try check(history == [0] && focusedHistory == [0],
              "latest selection keeps focus, main \(history), focused \(focusedHistory)")

    // A window reorder by the app itself is not a newer DockEcho selection.
    WindowActions.focus(first)
    try check(AX.perform(windows[1].element, kAXRaiseAction) && focusedIndex() == 1,
              "simulate the app reordering its own windows")
    try check(eventually { focusedIndex() == 0 }, "latest selection still retries its raise")

    let disconnected = DisconnectedScreen()
    let original = AX.frame(first.element)
    try check(ScreenGeometry.screen(withID: ScreenGeometry.displayID(disconnected)) == nil
              && !WindowActions.arrange(first, to: .left, on: disconnected), "reject layout on disconnected display")
    WindowActions.focus(first, onto: disconnected)
    try check(original != nil && AX.frame(first.element) == original, "ignore move to disconnected display")

    try check(WindowActions.minimizeAll(windows) == 3 && eventually {
        windows.allSatisfy { AX.bool($0.element, kAXMinimizedAttribute) == true }
    }, "minimize all")
    WindowActions.focus(first, onto: screen)
    try check(eventually { AX.bool(first.element, kAXMinimizedAttribute) == false }, "focus restores window")
    try check(WindowActions.close(first) && eventually { !WindowList.contains(first) }, "close")
    try check(!WindowActions.arrange(first, to: .right, on: screen) && !WindowActions.minimize(first),
              "ignore closed window")
}

do { try run() } catch { print(error); exit(1) }
