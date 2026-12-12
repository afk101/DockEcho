import AppKit

/// These never-ordered NSWindows use AppKit's real position/size implementation.
/// No activation, no hotkeys, and no screen configuration or system input.
final class Receiver: NSApplication {
    var probe: OutsidePanel?
    var samples = [Sample]()
    var closed = Set<Int>()
    override func accessibilityWindows() -> [Any]? {
        if let probe { return [probe] }
        return samples.indices.filter { !closed.contains($0) }.map { samples[$0] }
    }
    override func setAccessibilityFrontmost(_ flag: Bool) { exit(3) }
}

final class Sample: NSWindow {
    let kind: String
    var attempts = 0
    var refusePosition = false

    init(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ kind: String = "normal") {
        self.kind = kind
        var style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable]
        if kind != "fixed" { style.insert(.resizable) }
        super.init(contentRect: NSRect(x: x, y: y, width: width, height: 310),
                   styleMask: style, backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        title = "同名工作稿"
    }

    override func accessibilitySubrole() -> NSAccessibility.Subrole? {
        kind == "dialog" ? .dialog : .standardWindow
    }
    override func isAccessibilityMinimized() -> Bool { kind == "minimized" }
    override func accessibilityAttributeValue(_ attribute: NSAccessibility.Attribute) -> Any? {
        if kind == "fullscreen" && attribute.rawValue == "AXFullScreen" { return true }
        return super.accessibilityAttributeValue(attribute)
    }
    override func accessibilityIsAttributeSettable(_ attribute: NSAccessibility.Attribute) -> Bool {
        if kind == "locked" && attribute.rawValue == "AXPosition" { return false }
        return super.accessibilityIsAttributeSettable(attribute)
    }
    override func setFrameOrigin(_ point: NSPoint) {
        attempts += 1
        if !refusePosition { super.setFrameOrigin(point) }
    }
    override func setFrame(_ frame: NSRect, display flag: Bool) {
        attempts += 1
        if !refusePosition { super.setFrame(frame, display: flag) }
    }
    override func accessibilityPerformRaise() -> Bool { exit(3) }
    override func setAccessibilityMain(_ value: Bool) { exit(3) }
    override func setAccessibilityFocused(_ value: Bool) { exit(3) }
}

/// Exercise the unmodified WindowServer desktop check. Both endpoints must
/// remain physically outside *all* monitors. This clear panel cannot take focus.
final class OutsidePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    override func accessibilitySubrole() -> NSAccessibility.Subrole? { .standardWindow }
    static func outside(_ frame: NSRect) -> Bool {
        NSScreen.screens.allSatisfy { $0.frame.maxX + 300 < frame.minX }
    }
    override func setFrameOrigin(_ point: NSPoint) {
        if Self.outside(NSRect(origin: point, size: frame.size)) { super.setFrameOrigin(point) }
    }
    override func setFrame(_ frame: NSRect, display flag: Bool) {
        if Self.outside(frame) { super.setFrame(frame, display: flag) }
    }
    static func start() -> OutsidePanel {
        let left = NSScreen.screens.map { $0.frame.maxX }.max()!
        let rect = NSRect(x: left + 2000, y: 210, width: 450, height: 320)
        let probe = OutsidePanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel, .resizable],
                                 backing: .buffered, defer: false)
        probe.level = .normal
        probe.hidesOnDeactivate = false
        probe.isOpaque = false
        probe.backgroundColor = .clear
        probe.hasShadow = false
        probe.ignoresMouseEvents = true
        probe.isExcludedFromWindowsMenu = true
        probe.isRestorable = false
        probe.animationBehavior = .none
        probe.setFrame(rect, display: false)
        precondition(outside(probe.frame))
        probe.orderBack(nil)
        return probe
    }
}

setbuf(stdout, nil)
let app = Receiver.shared as! Receiver
precondition(app.activationPolicy() == .prohibited)
app.samples = [
    Sample(970, 130, 520), Sample(1240, 505, 440), Sample(859, 210, 430), Sample(100, 190, 430),
    Sample(920, 220, 410, "minimized"), Sample(960, 230, 390, "fullscreen"), Sample(980, 310, 460, "dialog"),
    Sample(940, 370, 860, "fixed"), Sample(950, 420, 875), Sample(940, 280, 430, "locked")
]
app.samples.forEach { $0.attempts = 0 }
DispatchQueue.main.async {
    if CommandLine.arguments.contains("--outside") { app.probe = OutsidePanel.start() }
    print("ready=\(getpid())")
}
FileHandle.standardInput.readabilityHandler = { handle in
    let command = String(decoding: handle.availableData, as: UTF8.self).trimmingCharacters(in: .newlines)
    DispatchQueue.main.async {
        precondition(!app.isActive && app.samples.allSatisfy { !$0.isVisible })
        if let probe = app.probe {
            precondition(!probe.isKeyWindow && !probe.isMainWindow && OutsidePanel.outside(probe.frame))
        }
        switch command {
        case "": app.probe?.orderOut(nil); exit(0)
        case "probe": print(NSStringFromRect(app.probe!.frame))
        case "frames": print(app.samples.map { NSStringFromRect($0.frame) }.joined(separator: "|"))
        case "writes": print(app.samples.map { String($0.attempts) }.joined(separator: "|"))
        case "manual":
            let window = app.samples[1]
            window.setFrameOrigin(NSPoint(x: 100, y: 250))
            window.attempts = 0 // this change was the fixture's, not an AX request
            print("ok")
        case "close":
            app.closed.insert(0)
            app.samples[0].close()
            print("ok")
        case "refuse":
            app.samples[1].refusePosition = true
            print("ok")
        default: exit(4)
        }
    }
}
DispatchQueue.main.asyncAfter(deadline: .now() + 45) { exit(2) }
app.run()
