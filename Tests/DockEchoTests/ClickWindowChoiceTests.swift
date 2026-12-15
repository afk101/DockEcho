import AppKit
import Carbon.HIToolbox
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

/// 像暂存预览的测试面板一样，只在进程内接收按键，不接管桌面焦点。
private final class KeyboardChoicePanel: CopyBrowser {
    override var isKeyWindow: Bool { icons != nil }
    override var isVisible: Bool { icons != nil }
    override func makeKeyAndOrderFront(_ sender: Any?) {}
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

    func testKeyboardCanChooseOneEligibleWindowWithoutEnablingMouseChoice() throws {
        let f = try MouseFixture()
        defer { f.close() }
        let source = ChoiceWindows()
        source.live = [source.b]
        let icon = try target(f.item)
        let panel = icon.screen.visibleFrame
        let context = WindowSearchContext(policy: PreviewPrivacy(defaults: f.defaults).policy(),
                                          destination: ScreenGeometry.displayKey(icon.screen), panel: panel)
        let request = try XCTUnwrap(source.request(f.item, context, .local))
        XCTAssertTrue(request.read { false }.isEmpty, "a click still needs a pair")
        XCTAssertEqual(request.read(includeSingle: true) { false }.map { $0.window.element }, [source.b])
    }

    func testKeyboardRechecksTheExactWindowBeforeFocusAndDelayedRaise() throws {
        let f = try MouseFixture()
        defer { f.close() }
        let source = ChoiceWindows()
        let icon = try target(f.item)
        let c = PreviewController(defaults: f.defaults, capture: { _, _, _ in XCTFail("titles only"); return nil })
        c.canReadChoice = { true }
        c.resolveChoice = source.request
        var focused = [AXUIElement](), allowed: (() -> Bool)?
        c.focusChoice = { info, order, check in
            XCTAssertEqual(order, .keyboardChoice)
            focused.append(info.element)
            allowed = check
        }
        defer { allowed = nil }
        func open() throws -> (CopyWindowSession, WindowInfo) {
            let visit = try XCTUnwrap(CopyWindowSession(for: f.item, at: icon, previews: c, defaults: f.defaults))
            var windows: [WindowInfo]?
            visit.load(cancel: {}) { windows = $0.flatMap(\.windows) }
            waitUntil { windows != nil }
            XCTAssertEqual(windows?.map(\.element), [source.a, source.b])
            return (visit, try XCTUnwrap(windows?.last))
        }
        let (stale, second) = try open()
        source.live = [source.a, source.replacement]
        stale.focus(second)
        XCTAssertTrue(focused.isEmpty, "same title, PID and CG ID do not replace the AX member")
        source.live = [source.a, source.b]
        let (valid, window) = try open()
        valid.focus(window)
        XCTAssertEqual(focused, [source.b])
        XCTAssertEqual(allowed?(), true)
        c.privacy.paused = true
        c.privacy.paused = false
        XCTAssertEqual(allowed?(), false)
    }

    func testKeyboardRetiresRowsButKeepsThePanelUntilTheExactWindowGetsFocus() throws {
        let f = ShortcutFixture(), apps = ToolApplications()
        defer { apps.clean(); f.cleanUp() }
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let url = try apps.make("文稿", identifier: "example.copy")
        let item = DockItem(id: "example.copy", url: url, name: "文稿", isRunning: true, kind: .app)
        let copy = DockWindow(defaults: f.defaults)
        copy.update(items: [item], settings: DockSettings(), on: screen)
        let icons = try XCTUnwrap((copy.contentView as? DockRootView)?.icons)
        let selection = try XCTUnwrap(CopySelection.first(in: icons))
        let source = ChoiceWindows()
        let c = PreviewController(defaults: f.defaults, capture: { _, _, _ in
            XCTFail("键盘标题列表不应取图")
            return nil
        })
        c.privacy.setAppMode(.titlesOnly, for: item.id)
        c.canReadChoice = { true }
        c.resolveChoice = source.request
        let panel = KeyboardChoicePanel(icons: icons, selection: selection, screen: { screen }, previews: c) {
            _, _ in XCTFail("window keys must not open the icon")
        }
        icons.panels.browser = panel
        panel.show()
        defer { panel.dismiss() }
        func press(_ code: Int, _ text: String) throws {
            panel.sendEvent(try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: text,
                charactersIgnoringModifiers: text, isARepeat: false, keyCode: UInt16(code))))
        }
        try press(kVK_UpArrow, "\u{f700}")
        try press(kVK_Return, "\r")
        waitUntil { panel.contentView is PreviewContentView }
        try press(kVK_DownArrow, "\u{f701}")
        let target = try XCTUnwrap(panel.firstResponder as? PreviewTileView)
        var submitted = [AXUIElement]()
        c.focusChoice = { info, order, current in
            XCTAssertEqual(order, .keyboardChoice)
            XCTAssertTrue(icons.browser === panel && panel.isKeyWindow, "ordering out first can refocus the previous window")
            XCTAssertNil(target.accessibilityLabel())
            XCTAssertFalse(target.accessibilityPerformPress())
            if current() { submitted.append(info.element) }
        }
        try press(kVK_Return, "\r")
        XCTAssertEqual(submitted, [source.b])
        XCTAssertNil(icons.panels.browser)
    }

    func testKeyboardDoesNotRequestAccessOrReviveCancelledReads() throws {
        let f = try MouseFixture()
        defer { f.close() }
        let icon = try target(f.item)
        let source = ChoiceWindows()
        let c = PreviewController(defaults: f.defaults)
        func session() -> CopyWindowSession? {
            CopyWindowSession(for: f.item, at: icon, previews: c, defaults: f.defaults)
        }
        var checks = 0
        c.canReadChoice = { checks += 1; return false }
        c.resolveChoice = { _, _, _ in XCTFail("no enumeration before permission"); return nil }
        f.defaults.set(false, forKey: ShortcutConstants.chooseKey)
        XCTAssertNil(session())
        f.defaults.set(true, forKey: ShortcutConstants.chooseKey)
        c.privacy.excludeApp(f.item.id, true)
        XCTAssertNil(session())
        XCTAssertEqual(checks, 0)
        c.privacy.excludeApp(f.item.id, false)
        XCTAssertNil(session())
        XCTAssertEqual(checks, 1)
        c.canReadChoice = { true }
        c.resolveChoice = source.request
        let interruptions: [() -> Void] = [
            { c.privacy.presentationProtected = true; c.privacy.presentationProtected = false },
            { f.defaults.set(false, forKey: ShortcutConstants.chooseKey); f.defaults.set(true, forKey: ShortcutConstants.chooseKey) },
            { NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: nil) },
            { NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: nil) }
        ]
        for interrupt in interruptions {
            let visit = try XCTUnwrap(session())
            var cancelled = 0
            visit.load(cancel: { cancelled += 1 }) { _ in XCTFail("stale results") }
            interrupt()
            XCTAssertEqual(cancelled, 1)
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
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
        try verifyImageRestriction { privacy, _, active in privacy.noScreenCapture = active }
    }

    func testAppRuleCancelsInFlightBatchAndRejectsOldGenerationAfterResume() throws {
        try verifyImageRestriction { privacy, id, active in
            privacy.setAppMode(active ? .titlesOnly : .standard, for: id)
        }
    }

    private func verifyImageRestriction(_ restrict: (PreviewPrivacy, String, Bool) -> Void) throws {
        _ = NSApplication.shared
        let f = try MouseFixture()
        defer { f.close() }
        f.defaults.set(true, forKey: MouseShortcutConstants.chooseKey)
        let icon = try target(f.item)
        let source = ChoiceWindows()
        var deliveries = [(CGWindowID, CGImage) -> Void]()
        var tasks = [Task<Void, Never>]()
        let c = PreviewController(defaults: f.defaults, capture: { _, _, receive in
            deliveries.append(receive)
            let task = Task { @MainActor in }
            tasks.append(task)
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
        c.focusChoice = { info, order, current in
            XCTAssertEqual(order, .windowFirst)
            if current() { focused = info.element }
        }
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
        let task = try XCTUnwrap(tasks.first)
        c.privacy.setAppMode(.titlesOnly, for: "org.example.other")
        XCTAssertFalse(task.isCancelled)
        XCTAssertNotNil(oldImage.image)
        restrict(c.privacy, f.item.id, true)
        XCTAssertNil(oldImage.image)
        XCTAssertTrue(task.isCancelled)
        XCTAssertTrue(try XCTUnwrap(content).isEmpty)
        XCTAssertFalse(c.isChoosing)
        let title = try open()
        XCTAssertTrue(try XCTUnwrap(content).isList)
        XCTAssertEqual(deliveries.count, 1)
        let iconView = try XCTUnwrap(title.subviews.compactMap { $0 as? NSImageView }.first)
        let placeholder = try XCTUnwrap(iconView.image)
        send(12, image)
        XCTAssertTrue(iconView.image === placeholder)
        XCTAssertTrue(title.accessibilityPerformPress())
        XCTAssertEqual(focused, source.b)
        restrict(c.privacy, f.item.id, false)
        XCTAssertEqual(deliveries.count, 1)
        let fresh = try open()
        XCTAssertFalse(try XCTUnwrap(content).isList)
        XCTAssertEqual(deliveries.count, 2)
        let view = try XCTUnwrap(fresh.subviews.compactMap { $0 as? NSImageView }.first)
        let freshIcon = try XCTUnwrap(view.image)
        // 新旧批次有相同的 PID、AX 成员与窗口号，强制旧回调在新面板打开后执行。
        send(12, image)
        XCTAssertEqual(successes, 1)
        XCTAssertTrue(view.image === freshIcon)
        try XCTUnwrap(deliveries.last)(12, image)
        XCTAssertEqual(successes, 2)
        XCTAssertFalse(view.image === freshIcon)
        let accepted = view.image
        send(12, image)
        XCTAssertTrue(view.image === accepted)
        XCTAssertEqual(successes, 2)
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
        c.focusChoice = { info, order, check in
            XCTAssertEqual(order, .windowFirst)
            focused.append(info.element)
            allowed = check
        }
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
