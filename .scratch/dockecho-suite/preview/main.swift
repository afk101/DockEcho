import AppKit
import SwiftUI
import UniformTypeIdentifiers

// The live check only addresses a private child with a fresh bundle ID.
// Events are delivered to the preview's NSPanel, never posted to the system.
let app = NSApplication.shared
let out = URL(fileURLWithPath: ".build/preview-check")
let names = ["本周计划", "会议记录 · 12 月", "设计评审 · 窗口预览与多屏工作区"]
let mode = CommandLine.arguments.last
app.setActivationPolicy(mode == "--fixture" || mode == "--live" ? .accessory : .prohibited)

func sampleWindow(_ i: Int, _ title: String) -> NSWindow {
    let area = NSScreen.screens[0].visibleFrame
    let frame = NSRect(x: area.minX + CGFloat(70 + i * 60), y: area.minY + CGFloat(80 + i * 60),
                       width: 450, height: 260)
    let window = NSWindow(contentRect: frame, styleMask: [.titled, .resizable, .miniaturizable, .closable],
                          backing: .buffered, defer: false)
    window.title = title
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView:
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: ["calendar", "note.text", "rectangle.3.group"][i]).font(.largeTitle)
            Text(title).font(.title).bold()
            Text("DockEcho · 独立测试窗口 \(i + 1)").font(.headline)
        }
        .padding(30).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .foregroundColor(.white).background([Color.indigo, .teal, .orange][i])
    )
    return window
}

if mode == "--fixture" {
    let windows = names.enumerated().map { i, title -> NSWindow in
        let window = sampleWindow(i, title)
        window.orderBack(nil)
        return window
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 60) { app.terminate(nil) }
    withExtendedLifetime(windows) { app.run() }
    exit(0)
}

struct Failure: Error { let reason: String }
func check(_ ok: Bool, _ message: String) throws {
    guard ok else { throw Failure(reason: message) }
    print("OK", message)
}

func pause(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
func eventually(_ test: () -> Bool) -> Bool {
    let until = Date().addingTimeInterval(3)
    while !test() && until.timeIntervalSinceNow > 0 { pause(0.02) }
    return test()
}

func bitmap(_ view: NSView) -> NSBitmapImageRep {
    view.layoutSubtreeIfNeeded()
    let pixels = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
    view.cacheDisplay(in: view.bounds, to: pixels)
    return pixels
}

func snapshot(_ view: NSView, _ name: String) throws {
    let pixels = bitmap(view)
    let url = out.appendingPathComponent("evidence/\(name).png")
    try pixels.representation(using: .png, properties: [:])!.write(to: url)
    print(name, view.bounds.size)
}

let suite = "DockEcho.PreviewCheck." + UUID().uuidString
let defaults = UserDefaults(suiteName: suite)!

func clickTile(_ tile: PreviewTileView, in panel: PreviewPanel, option: Bool) throws {
    let local = tile.convert(NSPoint(x: tile.bounds.midX, y: tile.bounds.midY), to: nil)
    guard let hit = panel.content.hitTest(local), hit === tile else { throw Failure(reason: "wrong tile hit") }
    for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        let event = NSEvent.mouseEvent(with: kind, location: local, modifierFlags: option ? [.option] : [],
                                       timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                       context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        // Hidden windows don't dispatch mouse events. For offscreen layout samples only,
        // exercise the responder at the actual hit point rather than bringing it forward.
        if panel.isVisible { panel.sendEvent(event) }
        else if kind == .leftMouseDown { hit.mouseDown(with: event) }
        else { hit.mouseUp(with: event) }
    }
}

func renderSamples() throws {
    let prefs = PreviewPreferences(defaults: defaults)
    let panel = PreviewPanel()
    let displays = [PreviewDisplay(id: 3, name: "Studio Display"), PreviewDisplay(id: 7, name: "内建显示屏")]
    let rows = (1...30).map { (n: Int) -> WindowInfo in
        let name = names[(n - 1) % names.count]
        let title = n == 30 ? "最后一个窗口 · 30" : name + " · " + String(n)
        return WindowInfo(element: AXUIElementCreateApplication(-1), windowID: CGWindowID(n), pid: -1,
                          title: title, isMinimized: n == 3)
    }
    let groups = PreviewGroup.make(rows, local: 7, sort: .system, displays: displays) { info in
        info.windowID == 30 ? nil : info.windowID == 1 || info.windowID == 3 ? 7 : 3
    }
    for dark in [false, true] {
        let style = dark ? "dark" : "light"
        prefs.mode = dark ? .list : .automatic
        prefs.magnify = dark
        prefs.originalFirst = dark
        prefs.sort = dark ? .title : .system
        prefs.delay = dark ? 0.5 : 0.3
        let page = VStack(alignment: .leading, spacing: 16) {
            Text("窗口预览").font(.title2).bold()
            PreviewSettingsPage(preferences: prefs)
        }
        .frame(width: dark ? 340 : 480).padding(20)
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(\.colorScheme, dark ? .dark : .light)
        let view = NSHostingView(rootView: page)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = view
        pause(0.1)
        try snapshot(view, "settings-\(style)")

        panel.appearance = window.appearance
        let grid = [PreviewGroup(label: "本屏 · 内建显示屏", windows: Array(rows.prefix(3))),
                    PreviewGroup(label: "其他屏 1 · Studio Display", windows: [rows[3]])]
        let gridSize = panel.content.show(appName: "文稿", groups: grid, placeholder: NSWorkspace.shared.icon(for: .plainText),
                                          available: NSSize(width: 800, height: 560), mode: .thumbnails, size: .medium)
        panel.setFrame(NSRect(origin: .zero, size: gridSize), display: false)
        for (i, row) in rows.prefix(4).enumerated() where !row.isMinimized {
            // No ScreenCaptureKit call or visible window: feed AppKit's own cached view bitmap.
            let sample = sampleWindow(i % names.count, row.title)
            sample.appearance = window.appearance
            pause(0.05)
            panel.content.setThumbnail(bitmap(sample.contentView!).cgImage!, for: row.windowID)
        }
        try snapshot(panel.content, "sample-grid-\(style)")
        let size = panel.content.show(appName: "文稿", groups: groups, placeholder: NSWorkspace.shared.icon(for: .plainText),
                                      available: NSSize(width: 320, height: 310), mode: prefs.mode, size: .medium)
        panel.setFrame(NSRect(origin: .zero, size: size), display: false)
        try snapshot(panel.content, "sample-\(style)")
        let scroll = panel.content.subviews.compactMap { $0 as? NSScrollView }.first!
        let last = scroll.documentView!.subviews.compactMap { $0 as? PreviewTileView }.last!
        try check(last.scrollToVisible(last.bounds) && scroll.documentVisibleRect.contains(last.frame)
                  && last.info.title.hasSuffix("30"), "scroll to last item")
        try snapshot(panel.content, "sample-last-\(style)")
        var selection: String?
        panel.content.onSelect = { window, option in selection = option ? window.title : nil }
        try clickTile(last, in: panel, option: true)
        try check(selection == "最后一个窗口 · 30", "Option click in scrolled \(style) list")
    }
}

func live() throws {
    guard AXIsProcessTrusted(), let screen = NSScreen.screens.first else { throw Failure(reason: "need AX and a display") }
    print("displays", NSScreen.screens.map(\.visibleFrame), "capture preflight", CGPreflightScreenCaptureAccess())
    let bundle = Bundle(url: out.appendingPathComponent("Sample.app"))!
    let id = bundle.bundleIdentifier!
    let child = Process()
    child.executableURL = bundle.executableURL
    child.arguments = ["--fixture"]
    try child.run()
    defer { if child.isRunning { child.terminate() } }
    let pid = child.processIdentifier
    func windows() -> [WindowInfo] {
        let matches = NSRunningApplication.runningApplications(withBundleIdentifier: id)
        guard child.isRunning, matches.count == 1, let sample = matches.first, sample.processIdentifier == pid
        else { return [] }
        return WindowList.windows(of: sample)
    }
    try check(eventually { Set(windows().map(\.title)) == Set(names) }, "three isolated windows")
    let anchor = NSRect(x: screen.visibleFrame.midX - 24, y: screen.visibleFrame.minY, width: 48, height: 48)
    let target = HoverTarget(bundleID: id, anchor: anchor, screen: screen, orientation: .bottom)
    let center = NSPoint(x: anchor.midX, y: anchor.midY)
    var point = center
    let controller = PreviewController(defaults: defaults, mouseLocation: { point })
    defer { controller.hideNow() }
    let prefs = controller.preferences
    let panel = app.windows.compactMap { $0 as? PreviewPanel }.first!
    func tiles(_ p: PreviewPanel) -> [PreviewTileView] {
        p.content.subviews.compactMap { $0 as? NSScrollView }.first?.documentView?.subviews
            .compactMap { $0 as? PreviewTileView } ?? []
    }
    func show(_ index: Int) throws -> PreviewTileView {
        point = center
        controller.hover(.app(target))
        let ready = eventually { panel.isVisible && tiles(panel).contains { $0.info.title == names[index] } }
        guard ready, let tile = tiles(panel).first(where: { $0.info.title == names[index] && $0.info.pid == pid }) else {
            throw Failure(reason: "no tile \(index), visible \(panel.isVisible), tiles \(tiles(panel).count)")
        }
        tile.scrollToVisible(tile.bounds)
        panel.content.layoutSubtreeIfNeeded()
        return tile
    }
    func pointInPanel(_ tile: PreviewTileView) -> NSPoint {
        tile.convert(NSPoint(x: tile.bounds.midX, y: tile.bounds.midY), to: nil)
    }
    func click(_ tile: PreviewTileView, option: Bool) throws {
        try clickTile(tile, in: panel, option: option)
        let owner = AXUIElementCreateApplication(pid)
        try check(eventually {
            guard !panel.isVisible, AX.bool(owner, kAXFrontmostAttribute) == true,
                  let focused = AX.element(owner, kAXFocusedWindowAttribute) else { return false }
            return CFEqual(focused, tile.info.element)
        }, "focus \(tile.info.title), Option=\(option), originalFirst=\(prefs.originalFirst)")
    }
    func menu(_ index: Int, _ prefix: String) throws -> WindowInfo {
        let tile = try show(index)
        let event = NSEvent.mouseEvent(with: .rightMouseDown, location: pointInPanel(tile), modifierFlags: [],
                                       timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                                       eventNumber: 0, clickCount: 1, pressure: 1)!
        guard let menu = tile.menu(for: event),
              let selected = menu.items.firstIndex(where: { $0.title.hasPrefix(prefix) && $0.isEnabled }) else {
            throw Failure(reason: "disabled or missing command \(prefix)")
        }
        menu.performActionForItem(at: selected)
        return tile.info
    }

    controller.hover(.app(target))
    pause(0.04)
    controller.hover(.away)
    pause(0.34)
    try check(!panel.isVisible, "pass over icon")
    controller.hover(.app(target))
    controller.hideNow()
    pause(0.34)
    try check(!panel.isVisible && panel.content.isEmpty, "no delayed reopening")
    prefs.delay = 0
    prefs.magnify = true
    panel.appearance = NSAppearance(named: .aqua)
    let first = try show(0)
    try check(!panel.isKeyWindow && !panel.isMainWindow && tiles(panel).count == 3, "non-activating grid")
    let images = tiles(panel).flatMap { $0.subviews.compactMap { $0 as? NSImageView } }
    if CGPreflightScreenCaptureAccess() {
        try check(eventually { images.count == 3 && images.allSatisfy { $0.image?.size.width ?? 0 >= 200 } },
                  "three window thumbnails")
    }
    try snapshot(panel.content, "live-light")
    point = panel.convertPoint(toScreen: pointInPanel(first))
    pause(0.1)
    controller.hideNow()
    pause(0.45)
    func zoom() -> PreviewZoomPanel? { app.windows.compactMap { $0 as? PreviewZoomPanel }.first { $0.isVisible } }
    try check(zoom() == nil && !panel.isVisible && panel.content.isEmpty, "hide cancels pending zoom")
    panel.appearance = NSAppearance(named: .darkAqua)
    let again = try show(0)
    point = panel.convertPoint(toScreen: pointInPanel(again))
    if CGPreflightScreenCaptureAccess() {
        try check(eventually { zoom() != nil }, "hover zoom visible")
        try snapshot(panel.content, "live-dark")
        try snapshot(zoom()!.contentView!, "live-zoom")
    }
    try click(again, option: false)
    try check(zoom() == nil, "selection clears zoom")
    prefs.mode = .list
    let second = try show(1)
    let before = AX.frame(second.info.element)
    try click(second, option: true)
    try check(AX.frame(second.info.element) == before, "original focus preserves position")
    prefs.originalFirst = true
    try click(show(0), option: false)
    try click(show(1), option: true)
    let minimized = try menu(0, "最小化")
    try check(eventually { AX.bool(minimized.element, kAXMinimizedAttribute) == true }, "minimize")
    let restored = try menu(0, "还原窗口")
    try check(eventually { AX.bool(restored.element, kAXMinimizedAttribute) == false }, "restore")
    for (prefix, layout) in [("在本屏左侧", WindowLayout.left), ("在本屏右侧", .right), ("填满本屏", .maximize)] {
        let info = try menu(0, prefix)
        let expected = ScreenGeometry.quartz(fromCocoa: layout.frame(in: screen.visibleFrame))
        try check(eventually {
            guard let actual = AX.frame(info.element) else { return false }
            return actual.origin == expected.origin && actual.width == expected.width
                && (0...1).contains(expected.height - actual.height)
        }, "\(prefix) \(AX.frame(info.element) as Any)")
    }
    let moved = try menu(0, "移到屏幕 1")
    try check(moved.screen.map(ScreenGeometry.displayID) == ScreenGeometry.displayID(screen), "move to selected display")
    _ = try menu(1, "最小化此应用")
    try check(eventually { windows().filter(\.isMinimized).count == 3 }, "minimize all three")
    try click(show(0), option: false)
    let closed = try menu(0, "关闭窗口")
    try check(eventually { !WindowList.contains(closed) && tiles(panel).count == 2 }, "close removes only selected tile")
    controller.hideNow()
    try click(show(1), option: false)
    _ = try menu(1, "关闭窗口")
    try check(eventually { windows().count == 1 }, "one window remains")
    controller.hideNow()
    prefs.skipSingle = true
    controller.hover(.app(target))
    pause(0.2)
    try check(!panel.isVisible, "skip single")
    prefs.skipSingle = false
    try click(show(2), option: false)
    prefs.mode = .thumbnails
    prefs.magnify = false
    var requests = 0
    var pending: Task<Void, Never>?
    let denied = PreviewController(defaults: defaults, capture: { _, _, _ in
        requests += 1
        // Refusal first. A later attempt stays in flight to exercise explicit cancellation.
        if requests == 1 { return nil }
        pending = Task { try? await Task.sleep(nanoseconds: 2_000_000_000) }
        return pending
    }, mouseLocation: { point })
    defer { denied.hideNow() }
    let fallback = app.windows.compactMap { $0 as? PreviewPanel }.first { $0 !== panel }!
    denied.hover(.app(target))
    try check(eventually { fallback.isVisible && requests == 1 }, "no image delivered")
    let tile = tiles(fallback)[0]
    try check(tile.info.title == names[2] && tile.subviews.compactMap { $0 as? NSImageView }.first?.image != nil,
              "fallback title and application icon")
    try snapshot(fallback.content, "capture-refused")
    denied.hideNow()
    denied.hover(.app(target))
    try check(eventually { fallback.isVisible && requests == 2 && pending != nil }, "capture pending")
    denied.isEnabled = false
    pause(0.4)
    try check(pending?.isCancelled == true && !fallback.isVisible && fallback.content.isEmpty, "disable cancels capture")
}

do {
    defer { defaults.removePersistentDomain(forName: suite) }
    if mode == "--live" { try live() } else { try renderSamples() }
} catch {
    print("FAIL", error)
    exit(1)
}
