import AppKit
import XCTest
@testable import DockEcho

/// The AX handles are identity tokens only. No events are posted or permissions requested.
private final class ChoiceWindows {
    let a = AXUIElementCreateApplication(-11)
    let b = AXUIElementCreateApplication(-12)
    let replacement = AXUIElementCreateApplication(-13)
    lazy var live = [a, b]
    var ids: [AXUIElement: CGWindowID] = [:]

    func request(_ item: DockItem, _ context: WindowSearchContext, _ scope: PreviewScope) -> ClickWindowChoice? {
        guard let installation = ApplicationTarget(item) else { return nil }
        let owner = WindowSearchApp(pid: -101, bundleID: item.id, name: item.name)
        var request = ClickWindowChoice(item: item, installation: installation, owner: owner, context: context, scope: scope)
        request.access.current = { _ in true }
        request.access.windows = { [self] _ in live }
        request.access.frame = { _, _, _ in context.panel }
        request.access.minimized = { _ in false }
        request.access.title = { _ in "同名文档" }
        request.number = { [self] in ids[$0] ?? ($0 == a ? 11 : 12) }
        return request
    }
}

@MainActor final class ClickWindowChoiceTests: XCTestCase {
    func testOnlyUnmodifiedDefaultClickCanChooseAndDoubleStillWins() throws {
        let f = try MouseFixture()
        let mouse = f.makeView().mouseShortcuts
        defer { mouse.cancel(); f.close() }
        var choices = 0
        func click(_ flags: NSEvent.ModifierFlags = [], up: NSEvent.ModifierFlags? = nil,
                   count: Int = 1, item: DockItem? = nil) throws {
            let hit = item ?? f.item
            mouse.begin(try f.event(.leftMouseDown, flags, count), at: hit)
            mouse.end(try f.event(.leftMouseUp, up ?? flags, count), at: hit, on: nil,
                      showPanel: { _ in XCTFail() }) { _ in choices += 1; return true }
        }
        XCTAssertFalse(f.defaults.chooseWindowOnClick)
        try click()
        f.defaults.set(true, forKey: MouseShortcutConstants.chooseKey)
        try click()
        XCTAssertEqual(choices, 1)
        XCTAssertEqual(f.requests, [.activate(f.item.url, onCopy: false)])
        XCTAssertEqual(f.frontReads + f.windowReads, 0)
        try click(item: DockItem(id: f.item.id, url: f.item.url, name: f.item.name, isRunning: false, kind: .app))
        try click(.shift)
        try click(.control)
        try click(.option, up: [])
        try click(up: .command)
        f.bind(.commandClick, to: .activate)
        f.bind(.optionClick, to: .activate)
        try click(.command)
        try click(.option)
        f.bind(.middleClick, to: .activate)
        mouse.begin(try f.event(.otherMouseDown, [], 1), at: f.item)
        mouse.end(try f.event(.otherMouseUp, [], 1), at: f.item, on: nil,
                  showPanel: { _ in XCTFail() }) { _ in XCTFail(); return true }
        f.bind(.activeClick, to: .activate)
        try click()
        XCTAssertEqual(f.requests, Array(repeating: .activate(f.item.url, onCopy: false), count: 10))
        f.bind(.activeClick, to: .toggleMinimize)
        try click()
        f.active = false
        try click()
        XCTAssertEqual(f.requests.suffix(2), [.window(1, .minimize), .window(1, .focus)])
        f.bind(.click, to: .originalScreen)
        try click()
        XCTAssertEqual(f.requests.last, .window(1, .focus))
        f.bind(.click, to: .off)
        try click()
        XCTAssertEqual(f.requests.count, 13)
        f.bind(.click, to: .activate)
        f.bind(.doubleClick, to: .maximize)
        try click()
        XCTAssertTrue(MouseShortcuts.waitingForChoice)
        try click(count: 2)
        XCTAssertEqual(f.requests.last, .window(1, .maximize))
        XCTAssertFalse(MouseShortcuts.waitingForChoice)
        try click()
        mouse.interrupt()
        RunLoop.main.run(until: Date().addingTimeInterval(NSEvent.doubleClickInterval + 0.05))
        XCTAssertEqual(choices, 1)
        XCTAssertEqual(f.requests.count, 14)
    }

    func testPrivacyScopeAndLiveIdentityBeforeCountingSameTitleWindows() throws {
        let f = try MouseFixture()
        defer { f.close() }
        let source = ChoiceWindows()
        let displays = ["local", "other", "secret"].enumerated().map { index, key in
            PreviewPrivacyDisplay(id: key, name: key, frame: NSRect(x: 100 * index, y: 0, width: 100, height: 100))
        }
        f.defaults.set(["secret"], forKey: PreviewPrivacyKeys.displays)
        let policy = PreviewPrivacyPolicy(rules: PreviewPrivacyRules(f.defaults), displays: displays)
        let context = WindowSearchContext(policy: policy, destination: "local", panel: displays[0].frame)
        let edge = AXUIElementCreateApplication(-14), offscreen = AXUIElementCreateApplication(-15)
        source.live = [source.a, source.a, source.b, edge, offscreen, source.replacement]
        let frames = [source.a: displays[0].frame, source.b: displays[1].frame,
                      edge: NSRect(x: 150, y: 0, width: 51, height: 50),
                      offscreen: NSRect(x: -150, y: 0, width: 10, height: 10)]
        for scope in PreviewScope.allCases {
            var request = try XCTUnwrap(source.request(f.item, context, scope))
            request.access.frame = { window, _, _ in frames[window] }
            var titles = [AXUIElement]()
            request.access.title = { titles.append($0); return "同名" }
            let rows = request.read { false }
            XCTAssertEqual(titles, scope == .all ? [source.a, source.b] : [source.a])
            XCTAssertEqual(rows.map(\.source), scope == .all ? ["local", "other"] : [])
        }
        source.live = [source.a, source.b]
        var request = try XCTUnwrap(source.request(f.item, context, .all))
        request.rows = request.read { false }
        let b = try XCTUnwrap(request.rows.last?.window)
        XCTAssertTrue(request.current([b]))
        source.ids[source.b] = 11
        XCTAssertFalse(request.current([b]))
        XCTAssertTrue(request.read { false }.isEmpty, "duplicated CG IDs cannot count twice")
        source.ids[source.b] = 12
        source.live = [source.a, source.replacement]
        XCTAssertFalse(request.current([b]), "same title and same number are not the original AX member")
        source.live = [source.a, source.b]
        request.access.title = { _ in source.live = [source.a]; return "同名" }
        XCTAssertLessThan(request.read { false }.count, 2)
    }

    private func target(_ item: DockItem) throws -> HoverTarget {
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let anchor = NSRect(x: screen.frame.midX, y: screen.frame.minY, width: 48, height: 64)
        return HoverTarget(bundleID: item.id, anchor: anchor, screen: screen, orientation: .bottom)
    }

    private func waitUntil(_ condition: () -> Bool, line: UInt = #line) {
        let end = Date().addingTimeInterval(2)
        while !condition(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(condition(), line: line)
    }

    func testFallbackWithoutPermissionPromptOrEarlyEnumeration() throws {
        _ = NSApplication.shared
        let f = try MouseFixture()
        defer { f.close() }
        let source = ChoiceWindows()
        let icon = try target(f.item)
        let c = PreviewController(defaults: f.defaults)
        defer { c.hideNow() }
        c.showChoice = { _, _ in XCTFail("No eligible pair") }
        var activations = 0, checks = 0, resolves = 0
        c.canReadChoice = { checks += 1; return false }
        c.resolveChoice = { _, _, _ in resolves += 1; return nil }
        func click() {
            let original = { activations += 1 }
            if !c.chooseWindow(for: f.item, at: icon, fallback: original) { original() }
        }
        click()
        f.defaults.set(true, forKey: MouseShortcutConstants.chooseKey)
        c.privacy.presentationProtected = true
        click()
        c.privacy.presentationProtected = false
        c.privacy.excludeApp(f.item.id, true)
        click()
        c.privacy.excludeApp(f.item.id, false)
        XCTAssertEqual(checks, 0)
        click()
        XCTAssertEqual(checks, 1)
        XCTAssertEqual(resolves, 0)
        c.canReadChoice = { true }
        click()
        XCTAssertEqual(resolves, 1)
        c.resolveChoice = source.request
        for list in [[], [source.a]] {
            source.live = list
            click()
            waitUntil { !c.isChoosing }
        }
        XCTAssertEqual(activations, 7)
        click()
        c.hideNow()
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        XCTAssertEqual(activations, 7, "cancelled reads must not trigger a late fallback")
        c.isEnabled = false
        c.canReadChoice = { XCTFail(); return false }
        click()
        XCTAssertEqual(activations, 8)
    }

    func testIconsOnlyRetiresInFlightThumbnailsAndKeepsExactClickSelection() throws {
        _ = NSApplication.shared
        let f = try MouseFixture()
        defer { f.close() }
        f.defaults.set(true, forKey: MouseShortcutConstants.chooseKey)
        let icon = try target(f.item)
        let source = ChoiceWindows()
        var deliveries = [(CGWindowID, CGImage) -> Void]()
        let task = Task { @MainActor in }
        let c = PreviewController(defaults: f.defaults, capture: { _, _, receive in
            deliveries.append(receive)
            return task
        })
        defer { c.hideNow() }
        c.preferences.mode = .thumbnails
        c.preferences.magnify = true
        c.canReadChoice = { true }
        c.resolveChoice = source.request
        var content: PreviewContentView?
        c.showChoice = { view, _ in content = view.content }
        var focused: AXUIElement?
        c.focusChoice = { info, current in if current() { focused = info.element } }
        var successes = 0
        c.onThumbnailSuccess = { successes += 1 }
        func open() throws -> PreviewTileView {
            content = nil
            XCTAssertTrue(c.chooseWindow(for: f.item, at: icon) { XCTFail("no app fallback") })
            waitUntil { content != nil }
            let scroll = content?.subviews.compactMap { $0 as? NSScrollView }.first
            let tiles = try XCTUnwrap(scroll?.documentView).subviews.compactMap { $0 as? PreviewTileView }
            return try XCTUnwrap(tiles.first { $0.info.element == source.b })
        }
        let old = try open()
        let oldImage = try XCTUnwrap(old.subviews.compactMap { $0 as? NSImageView }.first)
        let send = try XCTUnwrap(deliveries.first)
        let image = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
        send(12, image)
        XCTAssertEqual(successes, 1)
        c.privacy.noScreenCapture = true
        XCTAssertNil(oldImage.image)
        XCTAssertTrue(task.isCancelled)
        XCTAssertTrue(try XCTUnwrap(content).isEmpty)
        XCTAssertFalse(c.isChoosing)
        let title = try open()
        XCTAssertTrue(try XCTUnwrap(content).isList)
        XCTAssertEqual(deliveries.count, 1)
        send(12, image)
        XCTAssertTrue(title.accessibilityPerformPress())
        XCTAssertEqual(focused, source.b)
        c.privacy.noScreenCapture = false
        XCTAssertEqual(deliveries.count, 1)
        _ = try open()
        XCTAssertFalse(try XCTUnwrap(content).isList)
        XCTAssertEqual(deliveries.count, 2)
        send(12, image)
        XCTAssertEqual(successes, 1)
    }

    func testOldImagesAndSelectionsCannotReachAnotherClickOrReplacement() throws {
        _ = NSApplication.shared
        let f = try MouseFixture()
        defer { f.close() }
        let source = ChoiceWindows()
        let icon = try target(f.item)
        f.defaults.set(true, forKey: MouseShortcutConstants.chooseKey)
        var deliveries = [(CGWindowID, CGImage) -> Void]()
        let c = PreviewController(defaults: f.defaults, capture: { ids, _, receive in
            XCTAssertEqual(Set(ids), [11, 12])
            deliveries.append(receive)
            return nil
        })
        defer { c.hideNow() }
        c.canReadChoice = { true }
        c.resolveChoice = source.request
        let status = PermissionStatus(privacy: c.privacy, reports: { _ in (true, true) }, probe: { $0(true) })
        status.refresh()
        c.onThumbnailSuccess = status.thumbnailSucceeded
        var focused = [AXUIElement](), allowed: (() -> Bool)?
        c.focusChoice = { info, check in focused.append(info.element); allowed = check }
        var panel: PreviewPanel?
        c.showChoice = { view, _ in panel = view } // Never order a window in XCTest.
        func open() throws -> PreviewTileView {
            let count = deliveries.count
            XCTAssertTrue(c.chooseWindow(for: f.item, at: icon) { XCTFail("no app fallback") })
            waitUntil { deliveries.count == count + 1 }
            let scroll = panel?.content.subviews.compactMap { $0 as? NSScrollView }.first
            let tiles = try XCTUnwrap(scroll?.documentView).subviews.compactMap { $0 as? PreviewTileView }
            XCTAssertEqual(tiles.count, 2)
            return try XCTUnwrap(tiles.first { $0.info.element == source.b })
        }
        let retired = try open()
        c.hideNow()
        let current = try open()
        let thumb = try XCTUnwrap(current.subviews.compactMap { $0 as? NSImageView }.first)
        let initial = try XCTUnwrap(thumb.image)
        let pixel = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
        deliveries[0](12, pixel)
        XCTAssertEqual(status.snapshot.thumbnail, .unverified)
        retired.onSelect?(false)
        XCTAssertTrue(thumb.image === initial)
        XCTAssertTrue(c.isChoosing)
        deliveries[1](12, pixel)
        XCTAssertTrue(status.snapshot.confirmed(.screenRecording))
        XCTAssertFalse(thumb.image === initial)
        source.live = [source.a, source.replacement]
        current.onSelect?(false)
        XCTAssertFalse(c.isChoosing)
        source.live = [source.a, source.b]
        let invalidated = try open()
        c.privacy.presentationProtected = true
        c.privacy.presentationProtected = false
        invalidated.onSelect?(false)
        XCTAssertFalse(c.isChoosing)
        let disconnected = try open()
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
        disconnected.onSelect?(false)
        XCTAssertFalse(c.isChoosing)
        XCTAssertTrue(focused.isEmpty)
        XCTAssertTrue(try open().accessibilityPerformPress())
        XCTAssertEqual(focused, [source.b])
        XCTAssertEqual(allowed?(), true)
        c.privacy.paused = true
        c.privacy.paused = false
        XCTAssertEqual(allowed?(), false)
    }
}
