import AppKit

/// Real, never ordered NSWindows. AppKit itself handles AX position and size.
final class Receiver: NSApplication {
    var samples: [Sample] = []
    override func accessibilityWindows() -> [Any]? { samples }
    override func accessibilityMainWindow() -> Any? { samples.first }
    override func setAccessibilityFrontmost(_ flag: Bool) { print("unexpected frontmost") }
}

final class Sample: NSWindow {
    let number: Int
    init(_ number: Int, resizable: Bool) {
        self.number = number
        var style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable]
        if resizable { style.insert(.resizable) }
        super.init(contentRect: NSRect(x: 75, y: 240, width: 680, height: 480),
                   styleMask: style, backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        title = "测试窗口 \(number)"
    }
    // An unordered window in a prohibited app reports AXDialog by default.
    // The copy mover correctly accepts only the AXStandardWindow subrole.
    override func accessibilitySubrole() -> NSAccessibility.Subrole? { .standardWindow }
    override func setAccessibilityMain(_ value: Bool) { print("main \(number)") }
    override func setAccessibilityFocused(_ value: Bool) { print("unexpected focus") }
    override func accessibilityPerformRaise() -> Bool { print("raise \(number)"); return true }
}

setbuf(stdout, nil)
let receiver = Receiver.shared as! Receiver
precondition(receiver.activationPolicy() == .prohibited)
receiver.samples = [Sample(1, resizable: true), Sample(2, resizable: false)]
precondition(receiver.samples.allSatisfy { !$0.isVisible })
DispatchQueue.main.async { print("ready") }
FileHandle.standardInput.readabilityHandler = { handle in
    let command = String(decoding: handle.availableData, as: UTF8.self)
    DispatchQueue.main.async {
        precondition(!receiver.isActive && receiver.samples.allSatisfy { !$0.isVisible })
        if command.hasPrefix("frames") {
            print(receiver.samples.map { NSStringFromRect($0.frame) }.joined(separator: "|"))
        } else {
            exit(0)
        }
    }
}
DispatchQueue.main.asyncAfter(deadline: .now() + 30) { exit(2) }
receiver.run()
