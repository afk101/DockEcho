import AppKit
import Carbon.HIToolbox
import SwiftUI

NSApplication.shared.setActivationPolicy(.prohibited)
let out = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let folder = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
    .appendingPathComponent("封面校样", isDirectory: true)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
let suite = "DockEcho.FilePreview." + UUID().uuidString
let defaults = UserDefaults(suiteName: suite)!
defer { defaults.removePersistentDomain(forName: suite) }

// Distinguishable fixtures only. The images saved as evidence below come from the shipping views.
func sample(_ url: URL, evening: Bool) throws {
    let size = NSSize(width: 800, height: 600)
    let image = NSImage(size: size, flipped: false) { box in
        let sky = evening ? NSColor(srgbRed: 0.94, green: 0.39, blue: 0.20, alpha: 1)
                          : NSColor(srgbRed: 0.10, green: 0.50, blue: 0.74, alpha: 1)
        let pale = evening ? NSColor(srgbRed: 1, green: 0.78, blue: 0.42, alpha: 1)
                           : NSColor(srgbRed: 0.63, green: 0.89, blue: 0.90, alpha: 1)
        NSGradient(starting: pale, ending: sky)!.draw(in: box, angle: 90)
        NSColor.white.withAlphaComponent(0.9).setFill()
        NSBezierPath(ovalIn: NSRect(x: evening ? 538 : 460, y: evening ? 177 : 213, width: 190, height: 190)).fill()
        let ink = NSColor(srgbRed: 0.06, green: 0.13, blue: 0.23, alpha: 1)
        for i in 0..<3 {
            let path = NSBezierPath()
            path.move(to: .zero)
            for x in stride(from: 0, through: 800, by: 2) {
                let y = 169 - Double(i * 48) + sin(Double(x) / 122 + Double(i * 2)) * 50
                path.line(to: NSPoint(x: Double(x), y: y))
            }
            path.line(to: NSPoint(x: 800, y: 0))
            ink.withAlphaComponent(CGFloat(i + 1) / 3).setFill()
            path.fill()
        }
        let label = evening ? "晚霞  /  B" : "晨光  /  A"
        label.draw(at: NSPoint(x: 52, y: 438), withAttributes: [.font: NSFont.systemFont(ofSize: 66, weight: .semibold),
                                                               .foregroundColor: NSColor.white])
        (evening ? "18:40" : "06:20").draw(at: NSPoint(x: 54, y: 377),
            withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 39, weight: .medium), .foregroundColor: NSColor.white])
        return true
    }
    let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
    try rep.representation(using: .png, properties: [:])!.write(to: url)
}

func proof(_ url: URL) throws {
    var box = CGRect(x: 0, y: 0, width: 420, height: 510)
    let context = CGContext(url as CFURL, mediaBox: &box, nil)!
    for page in 1...2 {
        context.beginPDFPage(nil)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        let green = NSColor(srgbRed: 0.03, green: 0.47, blue: 0.34, alpha: 1)
        let label = page == 1 ? "封面校样" : "印刷检查"
        label.draw(at: NSPoint(x: 35, y: 402), withAttributes: [.font: NSFont.systemFont(ofSize: 44, weight: .semibold),
                                                                .foregroundColor: NSColor.black])
        "色彩方案    /    0\(page)".draw(at: NSPoint(x: 36, y: 353),
            withAttributes: [.font: NSFont.systemFont(ofSize: 22), .foregroundColor: green])
        for i in 0..<5 {
            green.withAlphaComponent(CGFloat(5 - i) / 5).setFill()
            NSRect(x: 35 + i * 70, y: 111, width: 70, height: 191).fill()
        }
        "第 \(page) 页".draw(at: NSPoint(x: 35, y: 44), withAttributes: [.font: NSFont.systemFont(ofSize: 19)])
        NSGraphicsContext.restoreGraphicsState()
        context.endPDFPage()
    }
    context.closePDF()
}

func waitFor(_ note: String, _ test: () -> Bool) {
    let expiry = Date().addingTimeInterval(4)
    while !test() && Date() < expiry { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    precondition(test(), note)
}

func snapshot(_ view: NSView, _ name: String) throws -> NSBitmapImageRep {
    precondition(view.window?.isVisible == false && !NSApp.isActive)
    view.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.08))
    let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
    view.cacheDisplay(in: view.bounds, to: rep)
    try rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent("evidence/\(name).png"))
    print(name, "\(rep.pixelsWide)×\(rep.pixelsHigh)")
    return rep
}

func checkRecipient() throws {
    let child = Process()
    child.executableURL = out.appendingPathComponent("Receiver")
    try child.run()
    child.waitUntilExit()
    precondition(child.terminationStatus == 0)
}

let a = folder.appendingPathComponent("A · 晨光.png")
let b = folder.appendingPathComponent("B · 晚霞（封面第二轮 · 送印前最终确认稿）.png")
let pdf = folder.appendingPathComponent("C · 色彩校样.pdf")
for i in 0..<27 { try Data().write(to: folder.appendingPathComponent("00 草稿 \(i).txt")) }
try sample(a, evening: false)
try sample(b, evening: true)
try proof(pdf)
let originals = try [a, b, pdf].map { try Data(contentsOf: $0) }
let screen = NSScreen.screens[0]
@MainActor func run(dark: Bool) throws {
    let label = dark ? "dark" : "light"
    let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    let frame = screen.visibleFrame
    let anchor = NSRect(x: dark ? frame.maxX - 312 : frame.midX, y: dark ? frame.midY : frame.minY, width: 42, height: 46)
    let target = HoverTarget(bundleID: folder.path, anchor: anchor, screen: screen, orientation: dark ? .left : .bottom)
    var pointer = NSPoint(x: anchor.midX, y: anchor.midY)
    let privacy = PreviewPrivacy(defaults: defaults)
    var shown: FolderPreviewPanel?
    let controller = FolderPreviewController(defaults: defaults, privacy: privacy, present: { shown = $0 },
        perform: { _, _ in fatalError("unexpected application launch") }, mouseLocation: { pointer })
    let prefs = controller.preferences
    prefs.enabled = true
    prefs.previewFiles = true
    prefs.delay = 0
    prefs.sort = .name
    let page = FolderPreviewSettingsPage(preferences: prefs).frame(width: dark ? 340 : 480).padding(20)
        .background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, dark ? .dark : .light)
    let host = NSHostingView(rootView: page)
    let settings = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize), styleMask: .borderless,
                            backing: .buffered, defer: false)
    settings.appearance = appearance
    settings.contentView = host
    _ = try snapshot(host, "settings-\(label)")
    controller.hover(.folder(folder, target))
    waitFor("listing") { shown != nil }
    let panel = shown!, content = panel.content
    panel.appearance = appearance
    let table = content.table, viewer = content.fileView
    precondition(!table.ownsKeyboard && !panel.isKeyWindow && !panel.isVisible && !NSApp.isActive)
    try checkRecipient()
    // Only simulate the OS key-window bit. Keep the real button, first responder and NSWindow event dispatch.
    table.keyWindow = { [weak panel] in $0 === panel }
    content.subviews.compactMap { $0 as? FolderButton }.first!.performClick(nil)
    precondition(panel.firstResponder === table && table.ownsKeyboard)
    func key(_ code: Int, _ chars: String = "") {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: panel.windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars,
            isARepeat: false, keyCode: UInt16(code))!
        panel.sendEvent(event)
    }
    key(kVK_End)
    key(kVK_UpArrow)
    key(kVK_UpArrow)
    precondition(table.selectedRow == 27 && table.items[27] == a)
    let position = table.visibleRect, listFrame = panel.frame
    _ = try snapshot(content, "list-\(label)")
    func check(_ url: URL, _ suffix: String) throws {
        waitFor(url.lastPathComponent) { viewer.title.stringValue == url.lastPathComponent && viewer.image.image != nil }
        precondition(frame.contains(panel.frame) && table.ownsKeyboard && table.items[table.selectedRow] == url)
        let rep = try snapshot(content, "\(suffix)-\(label)")
        let color = rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2)!.usingColorSpace(.deviceRGB)!
        if url == a { precondition(color.blueComponent > color.redComponent) }
        if url == b { precondition(color.redComponent > color.blueComponent) }
        if url == pdf { precondition(color.greenComponent > color.redComponent) }
    }
    key(kVK_Space, " ")
    try check(a, "a")
    key(kVK_DownArrow)
    try check(b, "b")
    key(kVK_DownArrow)
    try check(pdf, "pdf")
    key(kVK_RightArrow)
    waitFor("page 2") { viewer.image.accessibilityLabel()?.contains("第 2 页") == true }
    key(kVK_Space, " ")
    precondition(viewer.image.image == nil && viewer.title.stringValue.isEmpty && viewer.isHidden)
    precondition(table.ownsKeyboard && table.selectedRow == 29 && table.visibleRect == position && panel.frame == listFrame)
    key(kVK_Space, " ")
    waitFor("reopen") { viewer.image.image != nil }
    if dark {
        privacy.paused = true
    } else {
        pointer = NSPoint(x: frame.minX, y: frame.maxY)
        controller.hover(.away)
    }
    waitFor("privacy or pointer exit") { viewer.image.image == nil && viewer.title.stringValue.isEmpty && table.items.isEmpty }
    precondition(!panel.isVisible && !panel.isKeyWindow && !NSApp.isActive)
    try checkRecipient()
    print(label, "30 项，A / B / PDF 中心像素、第二页、列表位置、焦点、退出清空通过")
}
try MainActor.assumeIsolated {
    try run(dark: false)
    try run(dark: true)
}
let final = try [a, b, pdf].map { try Data(contentsOf: $0) }
precondition(originals == final)
print("三个原件逐字节未变；未占用前台")
