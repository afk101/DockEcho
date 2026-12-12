import AppKit

// Two real NSWindows, never ordered on screen. Record AX actions in this process
// rather than changing the front app, keyboard focus or the user's Dock.
final class Receiver: NSApplication {
    var samples = [Sample]()
    override func accessibilityWindows() -> [Any]? { samples }
    override func setAccessibilityFrontmost(_ flag: Bool) { print("front=\(flag)") }
}

final class Sample: NSWindow {
    let index: Int
    var minimized: Bool

    init(_ index: Int) {
        self.index = index
        minimized = index == 2
        super.init(contentRect: NSRect(x: 120 * index, y: 200, width: 360, height: 220),
                   styleMask: [.titled, .miniaturizable], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        title = "同名项目"
    }

    override func isAccessibilityMinimized() -> Bool { minimized }
    override func setAccessibilityMinimized(_ value: Bool) {
        minimized = value
        print("minimized[\(index)]=\(value)")
    }
    override func setAccessibilityMain(_ value: Bool) { print("main[\(index)]=\(value)") }
    override func setAccessibilityFocused(_ value: Bool) { print("focus[\(index)]=\(value)") }
    override func accessibilityPerformRaise() -> Bool {
        print("raise[\(index)]")
        return true
    }
}

setbuf(stdout, nil)
let receiver = Receiver.shared as! Receiver
precondition(receiver.activationPolicy() == .prohibited)
receiver.samples = [Sample(1), Sample(2)]
precondition(receiver.samples.allSatisfy { !$0.isVisible })
print("ready=\(getpid())")
FileHandle.standardInput.readabilityHandler = { handle in
    let command = String(decoding: handle.availableData, as: UTF8.self)
    DispatchQueue.main.async {
        if command.hasPrefix("close"), receiver.samples.count == 2 {
            receiver.samples.removeLast().close()
            print("closed")
        } else {
            exit(0)
        }
    }
}
DispatchQueue.main.asyncAfter(deadline: .now() + 20) { exit(2) }
receiver.run()
