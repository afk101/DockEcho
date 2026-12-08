import AppKit

// Local test windows only. No user documents are opened, saved, focused, or closed.
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let tag = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "DEProbe?"
guard ["DEProbeA", "DEProbeB"].contains(tag) else { exit(2) }
let screen = NSScreen.screens[0].visibleFrame
var windows = [NSWindow]()
for n in 1...(tag == "DEProbeA" ? 4 : 1) {
    let rect = NSRect(x: screen.minX + 90 + CGFloat(n)*9, y: screen.minY + 140 + CGFloat(n)*7, width: 260, height: 160)
    let win = NSWindow(contentRect:rect, styleMask:[.titled,.closable,.resizable], backing:.buffered, defer:false)
    win.title = "\(tag)-\(n)"
    win.backgroundColor = tag == "DEProbeA" ? .systemBlue : .systemOrange
    win.isReleasedWhenClosed = false
    win.orderBack(nil)
    windows.append(win)
}
app.run()
