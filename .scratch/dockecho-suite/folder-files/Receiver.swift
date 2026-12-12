import AppKit
import Carbon.HIToolbox

// A separate, non-activating AppKit responder. Do not synthesize events on the system event stream.
final class TextSink: NSView {
    var received = ""
    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with event: NSEvent) { received += event.characters ?? "" }
}
NSApplication.shared.setActivationPolicy(.prohibited)
let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 180, height: 80), styleMask: .borderless,
                      backing: .buffered, defer: false)
let sink = TextSink()
window.contentView = sink
precondition(window.makeFirstResponder(sink) && window.firstResponder === sink)
let space = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
    windowNumber: window.windowNumber, context: nil, characters: " ", charactersIgnoringModifiers: " ",
    isARepeat: false, keyCode: UInt16(kVK_Space))!
window.sendEvent(space)
precondition(sink.received == " " && !window.isVisible && !NSApp.isActive)
print("独立接收器：空格 1，窗口不上屏")
