import AppKit

// As in ../window-search, real AX calls reach separate, never-ordered NSWindows.
// Do not let any test request actually take the foreground or move a window.
final class Receiver: NSApplication {
    var samples = [Sample]()
    var actions = [String]()
    override func accessibilityWindows() -> [Any]? { samples }
    override func setAccessibilityFrontmost(_ flag: Bool) { actions.append("front=\(flag)") }
}

final class Sample: NSWindow {
    let index: Int
    var minimized = false
    var receiver: Receiver { NSApp as! Receiver }

    init(_ index: Int) {
        self.index = index
        super.init(contentRect: NSRect(x: 180, y: 200, width: 360, height: 220),
                   styleMask: [.titled, .miniaturizable], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        title = "同名项目"
    }

    override func isAccessibilityMinimized() -> Bool { minimized }
    override func setAccessibilityMinimized(_ value: Bool) {
        minimized = value
        receiver.actions.append("minimized[\(index)]=\(value)")
    }
    override func setAccessibilityMain(_ value: Bool) { receiver.actions.append("main[\(index)]=\(value)") }
    override func setAccessibilityFocused(_ value: Bool) { receiver.actions.append("focus[\(index)]=\(value)") }
    override func accessibilityPerformRaise() -> Bool {
        receiver.actions.append("raise[\(index)]")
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
    let command = String(decoding: handle.availableData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    DispatchQueue.main.async {
        switch command {
        case "rename":
            receiver.samples[1].title = "调研记录 · 已改标题"
            receiver.samples[1].minimized = true
            receiver.samples.reverse()
        case "replace":
            let old = receiver.samples.removeFirst()
            old.close()
            let replacement = Sample(3)
            replacement.title = old.title
            receiver.samples.insert(replacement, at: 0)
        case "events":
            print(receiver.actions.joined(separator: ";"))
            receiver.actions.removeAll()
            return
        default: exit(0)
        }
        precondition(receiver.samples.allSatisfy { !$0.isVisible } && !receiver.isActive)
        print("done")
    }
}
DispatchQueue.main.asyncAfter(deadline: .now() + 30) { exit(2) }
receiver.run()
