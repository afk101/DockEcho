import AppKit
import Carbon.HIToolbox

private extension DockOrientation {
    var inwardArrow: (key: Int, direction: String) {
        switch self {
        case .bottom: return (kVK_UpArrow, "向上")
        case .left: return (kVK_RightArrow, "向右")
        case .right: return (kVK_LeftArrow, "向左")
        }
    }
}

extension DockItem {
    /// 键盘、分页和“更多”都只打开所选安装，不能按标识转交给另一份正在运行的应用。
    var exactCopyItem: DockItem? {
        guard kind == .app else { return self }
        guard !name.isEmpty, let target = LaunchTarget(copyApplication: url),
              target.application.identifier == id, target.url.path == url.standardizedFileURL.path,
              pin == nil || pin == target else { return nil }
        var exact = self
        exact.pin = target
        return exact
    }
}

/// 只记当前图标，不保留一个可能已经指向别的应用的下标。每次移动只核验经过的候选项。
@MainActor
struct CopySelection {
    let item: DockItem
    let frame: NSRect
    private let installation: LaunchTarget
    private let position: Int
    private let page: Int
    private let orientation: DockOrientation

    private init?(in icons: IconsView, at index: Int, reveal: Bool, expected: LaunchTarget? = nil) {
        let item = icons.items[index]
        guard item.kind == .app, let target = item.exactCopyItem?.pin, expected == nil || expected == target else { return nil }
        // 先验身份，再翻页，最后核对真实绘制范围。绝不因跳过失效项短暂切到它所在的页。
        if reveal { icons.revealForBrowsing(index) }
        guard let rect = icons.visibleAppFrame(at: index) else { return nil }
        self.item = item
        position = index
        page = icons.page
        orientation = icons.metrics.orientation
        frame = rect
        installation = target
    }

    static func first(in icons: IconsView) -> Self? {
        let start = icons.pageRange.lowerBound
        for step in icons.items.indices {
            let i = (start + step) % icons.items.count
            if let selection = Self(in: icons, at: i, reveal: true) { return selection }
        }
        return nil
    }

    private func index(in icons: IconsView) -> Int? {
        // 同一安装可能同时出现在多格。只有这一格的条目没变时才使用原下标。
        if icons.items.indices.contains(position), icons.items[position] == item { return position }
        return icons.items.firstIndex {
            $0.kind == .app && $0.id == item.id && $0.url == item.url &&
                $0.pin == item.pin && $0.runningOnly == item.runningOnly && $0.inRecentSection == item.inRecentSection
        }
    }

    func current(in icons: IconsView, reveal: Bool = false) -> Self? {
        guard let i = index(in: icons) else { return nil }
        return Self(in: icons, at: i, reveal: reveal, expected: installation)
    }

    func moved(in icons: IconsView, forward: Bool) -> Self? {
        guard let start = index(in: icons) else { return nil }
        let count = icons.items.count
        for step in 1..<count {
            let i = (start + (forward ? step : count - step)) % count
            if let next = Self(in: icons, at: i, reveal: true) { return next }
        }
        return self
    }

    /// 选窗期间不翻页，也不把原来的位置交给新图标。
    func stillInPlace(in icons: IconsView) -> Bool {
        guard icons.page == page, icons.metrics.orientation == orientation,
              let now = current(in: icons) else { return false }
        return now.position == position && now.frame == frame && now.item.isRunning
    }

    /// 只给本次打开加上精确安装约束，不修改副本、固定工具集或数字键。
    var activationItem: DockItem {
        var exact = item
        exact.pin = installation
        return exact
    }
}

/// 单次使用的非激活面板。只借键盘，鼠标仍直接落到原来的副本或其他应用。
class CopyBrowser: DockPopoverPanel {
    private(set) weak var icons: IconsView?
    private weak var previousKey: NSWindow?
    private var selection: CopySelection
    private let screenIfCurrent: () -> NSScreen?
    private let activate: (DockItem, NSScreen) -> Void
    private weak var previews: PreviewController?
    private var session: CopyWindowSession?

    init(icons: IconsView, selection: CopySelection, screen: @escaping () -> NSScreen?,
         previews: PreviewController? = nil,
         activate: @escaping (DockItem, NSScreen) -> Void) {
        self.icons = icons
        self.selection = selection
        screenIfCurrent = screen
        self.previews = previews
        self.activate = activate
        super.init(content: NSView())
        ignoresMouseEvents = true
        hasShadow = false
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { icons != nil }

    func show() {
        previousKey = NSApp.keyWindow
        refresh()
        guard icons != nil else { return }
        makeKeyAndOrderFront(nil)
        if !isKeyWindow { dismiss() }
    }

    func refresh() {
        if session != nil {
            if !validOrigin { dismiss() }
            return
        }
        guard let icons, icons.browser === self, let screen = screenIfCurrent(), let current = selection.current(in: icons, reveal: true),
              screen.frame.contains(current.frame) else { return dismiss() }
        display(current, in: icons, on: screen)
    }

    private func display(_ next: CopySelection, in icons: IconsView, on screen: NSScreen, message: String? = nil) {
        selection = next
        let focus = CopyFocus(next, orientation: icons.metrics.orientation, bounds: screen.frame,
                              contrast: icons.increasedContrast, choose: icons.defaults.chooseWindowWithArrows,
                              message: message)
        if icons.pages.overflows {
            focus.setAccessibilityValue("已选中，系统焦点色边框，第 \(icons.page + 1) 页，共 \(icons.pages.ranges.count) 页")
        }
        appearance = icons.effectiveAppearance
        retireContent()
        hasShadow = false
        setFrame(focus.frame, display: false)
        contentView = focus
        guard makeFirstResponder(focus) else { return dismiss() }
        NSAccessibility.post(element: focus, notification: .focusedUIElementChanged)
    }

    override func sendEvent(_ event: NSEvent) {
        guard event.type == .keyDown else { return super.sendEvent(event) }
        guard event.window === self, isKeyWindow, let icons, icons.browser === self else { return }
        guard event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty else { return }
        if session != nil { return windowKey(event, in: icons) }
        guard firstResponder === contentView else { return dismiss() }
        let horizontal = icons.metrics.orientation == .bottom
        switch Int(event.keyCode) {
        case kVK_Escape: dismiss()
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if !event.isARepeat { _ = open(contentView) }
        case (horizontal ? kVK_RightArrow : kVK_DownArrow): move(forward: true)
        case (horizontal ? kVK_LeftArrow : kVK_UpArrow): move(forward: false)
        case icons.metrics.orientation.inwardArrow.key:
            if !event.isARepeat && icons.defaults.chooseWindowWithArrows { enterWindows(in: icons) }
        default: break
        }
    }

    private var validOrigin: Bool {
        guard let icons, icons.browser === self, let screen = screenIfCurrent() else { return false }
        return screen.frame.contains(selection.frame) && selection.stillInPlace(in: icons)
    }

    private func enterWindows(in icons: IconsView) {
        guard let screen = screenIfCurrent(), let current = selection.current(in: icons),
              screen.frame.contains(current.frame) else { return dismiss() }
        let icon = HoverTarget(bundleID: current.item.id, anchor: current.frame, screen: screen,
                               orientation: icons.metrics.orientation)
        guard let previews, let visit = CopyWindowSession(for: current.activationItem, at: icon,
                                                         previews: previews, defaults: icons.defaults) else {
            let message: String
            if previews?.isEnabled == false { message = CopyFocusStyle.previewsOff }
            else if !Permissions.accessibilityReported { message = CopyFocusStyle.needsAccess }
            else { message = CopyFocusStyle.empty }
            return display(current, in: icons, on: screen, message: message)
        }
        session = visit
        display(current, in: icons, on: screen, message: CopyFocusStyle.loading)
        visit.load(cancel: { [weak self] in self?.dismiss() }) { [weak self, weak visit] groups in
            guard let self, let visit, self.session === visit else { return }
            self.showWindows(groups, at: visit.placement)
        }
    }

    private func showWindows(_ groups: [PreviewGroup], at placement: PreviewPlacement) {
        guard let icons, isKeyWindow, isVisible, firstResponder === contentView, validOrigin else { return dismiss() }
        guard !groups.isEmpty else { return returnToIcon(message: CopyFocusStyle.empty) }
        let list = PreviewContentView()
        let item = selection.item
        let size = list.showKeyboardList(appName: item.name, groups: groups,
                                         placeholder: NSWorkspace.shared.icon(forFile: item.url.path),
                                         available: placement.region.size)
        list.onSelect = { [weak self, weak list] window, _ in
            guard let self, let list, self.contentView === list else { return }
            self.openWindow(window)
        }
        retireContent()
        setFrame(placement.frame(for: size), display: false)
        hasShadow = true
        contentView = list
        if !list.focusKeyboardRow(offset: 0, contrast: icons.increasedContrast) { dismiss() }
    }

    private func windowKey(_ event: NSEvent, in icons: IconsView) {
        let key = Int(event.keyCode)
        if key == kVK_Escape { return returnToIcon() }
        // A slow AX read must never route Return to the underlying app icon.
        guard let list = contentView as? PreviewContentView else { return }
        guard let tile = firstResponder as? PreviewTileView, tile.isAccessibilitySelected() else { return dismiss() }
        switch key {
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if !event.isARepeat { openWindow(tile.info) }
        case kVK_UpArrow, kVK_DownArrow:
            if !list.focusKeyboardRow(offset: key == kVK_UpArrow ? -1 : 1, contrast: icons.increasedContrast) {
                dismiss()
            }
        default: break
        }
    }

    private func openWindow(_ window: WindowInfo) {
        defer { dismiss() }
        guard let session, isKeyWindow, isVisible, validOrigin else { return }
        // 先注销列表，但要等目标获得焦点后才归还键盘，否则系统会先把旧窗口变为 key。
        retireContent()
        guard isKeyWindow, validOrigin else { return }
        session.focus(window)
    }

    private func returnToIcon(message: String? = nil) {
        guard let icons, validOrigin, let screen = screenIfCurrent() else { return dismiss() }
        session = nil
        display(selection, in: icons, on: screen, message: message)
    }

    private func move(forward: Bool) {
        guard let icons, let screen = screenIfCurrent(), let current = selection.current(in: icons),
              let next = current.moved(in: icons, forward: forward),
              screen.frame.contains(next.frame) else { return dismiss() }
        display(next, in: icons, on: screen)
    }

    fileprivate func open(_ sender: NSView?) -> Bool {
        guard session == nil, let icons, icons.browser === self, isKeyWindow, isVisible,
              sender === contentView, firstResponder === sender else { return false }
        // 先注销键盘和旧辅助功能控件。归还焦点可能触发同步回调，之后再核对目标。
        dismiss()
        guard icons.panels.browser == nil, let screen = screenIfCurrent(), let current = selection.current(in: icons),
              screen.frame.contains(current.frame) else { return false }
        activate(current.activationItem, screen)
        return true
    }

    override func cancelOperation(_ sender: Any?) {
        if session != nil { returnToIcon() } else { dismiss() }
    }

    override func resignKey() {
        super.resignKey()
        dismiss()
    }

    private func retireContent() {
        (contentView as? CopyFocus)?.retire()
        if let list = contentView as? PreviewContentView {
            list.onSelect = nil
            list.clear()
        }
    }

    func dismiss() {
        guard let icons else { return }
        let restore = isKeyWindow ? previousKey : nil
        previousKey = nil
        self.icons = nil
        if icons.panels.browser === self { icons.panels.browser = nil }
        session = nil
        retireContent()
        orderOut(nil)
        contentView = nil
        if NSApp.isActive, NSApp.keyWindow == nil, let restore, restore.isVisible { restore.makeKey() }
    }
}

private final class CopyFocus: NSView {
    private typealias Style = CopyFocusStyle
    private let ring: NSRect
    private let label: NSRect
    private let text: NSAttributedString
    private let contrast: Bool

    init(_ selection: CopySelection, orientation: DockOrientation, bounds: NSRect, contrast: Bool,
         choose: Bool, message: String?) {
        self.contrast = contrast
        let name = selection.item.name + (message.map { PreviewPanelConstants.captionSeparator + $0 } ?? "")
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingMiddle
        text = NSAttributedString(string: name, attributes: [
            .font: NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .medium),
            .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph
        ])
        let icon = selection.frame
        let size = text.size()
        let width = min(bounds.width, Style.maxWidth, ceil(size.width) + 2 * Style.padding.width)
        let height = ceil(size.height) + 2 * Style.padding.height
        var nameRect = NSRect(x: icon.midX - width / 2, y: icon.midY - height / 2, width: width, height: height)
        switch orientation {
        case .bottom: nameRect.origin.y = icon.maxY + Style.gap
        case .left: nameRect.origin.x = icon.maxX + Style.gap
        case .right: nameRect.origin.x = icon.minX - Style.gap - width
        }
        nameRect.origin.x = max(bounds.minX, min(round(nameRect.minX), bounds.maxX - width))
        nameRect.origin.y = max(bounds.minY, min(round(nameRect.minY), bounds.maxY - height))
        let frame = icon.union(nameRect).integral
        ring = icon.offsetBy(dx: -frame.minX, dy: -frame.minY)
        label = nameRect.offsetBy(dx: -frame.minX, dy: -frame.minY)
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(ShortcutAction.browseCopy.title + "：" + name)
        setAccessibilitySelected(true)
        setAccessibilityValue("已选中，系统焦点色边框")
        let action = choose ? orientation.inwardArrow.direction + "选择窗口，" : ""
        setAccessibilityHelp((orientation == .bottom ? "左右" : "上下") + "方向键选择应用，" + action + "回车打开，Esc 退出。")
    }

    required init?(coder: NSCoder) { nil }
    override var acceptsFirstResponder: Bool { true }

    func retire() {
        setAccessibilityElement(false)
        setAccessibilitySelected(false)
        setAccessibilityLabel(nil)
        setAccessibilityValue(nil)
        setAccessibilityHelp(nil)
    }

    override func accessibilityPerformPress() -> Bool {
        isAccessibilitySelected() && (window as? CopyBrowser)?.open(self) == true
    }

    override func draw(_ dirtyRect: NSRect) {
        let width = contrast ? Style.prominentRing : Style.ring
        let inset = (width + 1) / 2
        let radius = ring.width * Style.radiusFraction
        let outline = NSBezierPath(roundedRect: ring.insetBy(dx: inset, dy: inset), xRadius: radius, yRadius: radius)
        outline.lineWidth = width + 1
        NSColor.windowBackgroundColor.setStroke()
        outline.stroke()
        outline.lineWidth = width
        NSColor.keyboardFocusIndicatorColor.withAlphaComponent(1).setStroke()
        outline.stroke()
        let surface = NSBezierPath(roundedRect: label.insetBy(dx: 0.5, dy: 0.5),
                                   xRadius: Style.gap, yRadius: Style.gap)
        NSColor.windowBackgroundColor.setFill()
        surface.fill()
        (contrast ? NSColor.labelColor : NSColor.separatorColor).setStroke()
        surface.stroke()
        text.draw(in: label.insetBy(dx: Style.padding.width, dy: Style.padding.height))
    }
}
