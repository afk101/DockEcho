import AppKit

/// These windows are real but never ordered. Only this fixture models a frontmost
/// app, a focused window and the AX flags; no macOS focus or Space is changed.
final class Receiver: NSApplication {
    var samples = [Sample]()
    var focus = 1
    var missing = false
    override func accessibilityWindows() -> [Any]? { missing ? Array(samples.dropFirst()) : samples }
    override func accessibilityFocusedWindow() -> Any? { samples[focus] }
    override func isAccessibilityFrontmost() -> Bool { true }
    override func setAccessibilityFrontmost(_ flag: Bool) { exit(3) }
}

final class Sample: NSWindow {
    var state = "normal"
    var attempts = 0

    init(x: CGFloat, y: CGFloat, resize: Bool) {
        var style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable]
        if resize { style.insert(.resizable) }
        super.init(contentRect: NSRect(x: x, y: y, width: 480, height: 360),
                   styleMask: style, backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        title = "同名样本"
    }

    override func accessibilitySubrole() -> NSAccessibility.Subrole? {
        state == "dialog" ? .dialog : .standardWindow
    }
    override func isAccessibilityMinimized() -> Bool { state == "minimized" }
    override func accessibilityAttributeValue(_ attribute: NSAccessibility.Attribute) -> Any? {
        if state == "fullscreen" && attribute.rawValue == "AXFullScreen" { return true }
        return super.accessibilityAttributeValue(attribute)
    }
    private func accepts(_ origin: NSPoint) -> Bool {
        attempts += 1
        return state != "refuse" && !(state == "blockedReturn" && origin.x == NSScreen.screens[0].visibleFrame.minX)
    }
    override func setFrameOrigin(_ point: NSPoint) {
        if accepts(point) { super.setFrameOrigin(point) }
    }
    override func setFrame(_ frame: NSRect, display flag: Bool) {
        if accepts(frame.origin) { super.setFrame(frame, display: flag) }
    }
    override func accessibilityPerformRaise() -> Bool { exit(3) }
    override func setAccessibilityMain(_ value: Bool) { exit(3) }
    override func setAccessibilityFocused(_ value: Bool) { exit(3) }
}

setbuf(stdout, nil)
let app = Receiver.shared as! Receiver
precondition(app.activationPolicy() == .prohibited)
app.samples = [Sample(x: 80, y: 170, resize: true), Sample(x: 810, y: 255, resize: true),
               Sample(x: 405, y: 310, resize: false)]
app.samples.forEach { $0.attempts = 0 }
DispatchQueue.main.async { print("ready") }
FileHandle.standardInput.readabilityHandler = { handle in
    let command = String(decoding: handle.availableData, as: UTF8.self).trimmingCharacters(in: .newlines)
    DispatchQueue.main.async {
        precondition(!app.isActive && app.samples.allSatisfy { !$0.isVisible })
        switch command {
        case "": exit(0)
        case "frames": print(app.samples.map { NSStringFromRect($0.frame) }.joined(separator: "|"))
        case "writes": print(app.samples.map { String($0.attempts) }.joined(separator: "|"))
        default:
            app.focus = command == "focus" ? 0 : 1
            app.missing = command == "missing"
            app.samples[0].state = command
            app.samples[1].state = ["reject", "blockedReturn"].contains(command) ? "refuse" : "normal"
            print("ok")
        }
    }
}
DispatchQueue.main.asyncAfter(deadline: .now() + 45) { exit(2) }
app.run()
