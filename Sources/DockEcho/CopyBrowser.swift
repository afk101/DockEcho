import AppKit
import Carbon.HIToolbox

/// 只记当前图标，不保留一个可能已经指向别的应用的下标。每次移动只核验经过的候选项。
@MainActor
struct CopySelection {
    let item: DockItem
    let frame: NSRect
    private let installation: LaunchTarget

    private init?(in icons: IconsView, at index: Int) {
        guard let rect = icons.visibleAppFrame(at: index) else { return nil }
        let item = icons.items[index]
        guard !item.name.isEmpty, let target = LaunchTarget(copyApplication: item.url),
              target.application.identifier == item.id, target.url.path == item.url.standardizedFileURL.path,
              item.pin == nil || item.pin == target else { return nil }
        self.item = item
        frame = rect
        installation = target
    }

    static func first(in icons: IconsView) -> Self? {
        for i in icons.items.indices {
            if let selection = Self(in: icons, at: i) { return selection }
        }
        return nil
    }

    private func index(in icons: IconsView) -> Int? {
        icons.items.firstIndex {
            $0.kind == .app && $0.id == item.id && $0.url == item.url &&
                $0.pin == item.pin && $0.runningOnly == item.runningOnly
        }
    }

    func current(in icons: IconsView) -> Self? {
        guard let i = index(in: icons), let next = Self(in: icons, at: i),
              next.installation == installation else { return nil }
        return next
    }

    func moved(in icons: IconsView, forward: Bool) -> Self? {
        guard let start = index(in: icons) else { return nil }
        let count = icons.items.count
        for step in 1..<count {
            let i = (start + (forward ? step : count - step)) % count
            if let next = Self(in: icons, at: i) { return next }
        }
        return self
    }

    /// 只给本次打开加上精确安装约束，不修改副本、固定工具集或数字键。
    var activationItem: DockItem {
        var exact = item
        exact.pin = installation
        return exact
    }
}

/// 单次使用的非激活面板。只借键盘，鼠标仍直接落到原来的副本或其他应用。
final class CopyBrowser: DockPopoverPanel {
    private(set) weak var icons: IconsView?
    private weak var previousKey: NSWindow?
    private var selection: CopySelection
    private let screenIfCurrent: () -> NSScreen?
    private let activate: (DockItem, NSScreen) -> Void

    init(icons: IconsView, selection: CopySelection, screen: @escaping () -> NSScreen?,
         activate: @escaping (DockItem, NSScreen) -> Void) {
        self.icons = icons
        self.selection = selection
        screenIfCurrent = screen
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
        guard let icons, icons.browser === self, let screen = screenIfCurrent(), let current = selection.current(in: icons),
              screen.frame.contains(current.frame) else { return dismiss() }
        display(current, in: icons, on: screen)
    }

    private func display(_ next: CopySelection, in icons: IconsView, on screen: NSScreen) {
        selection = next
        let focus = CopyFocus(next, orientation: icons.metrics.orientation, bounds: screen.frame,
                              contrast: icons.increasedContrast)
        appearance = icons.effectiveAppearance
        setFrame(focus.frame, display: false)
        (contentView as? CopyFocus)?.retire()
        contentView = focus
        guard makeFirstResponder(focus) else { return dismiss() }
        NSAccessibility.post(element: focus, notification: .focusedUIElementChanged)
    }

    override func sendEvent(_ event: NSEvent) {
        guard event.type == .keyDown else { return super.sendEvent(event) }
        guard event.window === self, isKeyWindow, let icons, icons.browser === self else { return }
        guard firstResponder === contentView else { return dismiss() }
        guard event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty else { return }
        let horizontal = icons.metrics.orientation == .bottom
        switch Int(event.keyCode) {
        case kVK_Escape: dismiss()
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if !event.isARepeat { _ = open(contentView) }
        case (horizontal ? kVK_RightArrow : kVK_DownArrow): move(forward: true)
        case (horizontal ? kVK_LeftArrow : kVK_UpArrow): move(forward: false)
        default: break
        }
    }

    private func move(forward: Bool) {
        guard let icons, let screen = screenIfCurrent(), let current = selection.current(in: icons),
              let next = current.moved(in: icons, forward: forward),
              screen.frame.contains(next.frame) else { return dismiss() }
        display(next, in: icons, on: screen)
    }

    fileprivate func open(_ sender: NSView?) -> Bool {
        guard let icons, icons.browser === self, isKeyWindow, isVisible,
              sender === contentView, firstResponder === sender else { return false }
        // 先注销键盘和旧辅助功能控件。归还焦点可能触发同步回调，之后再核对目标。
        dismiss()
        guard icons.panels.browser == nil, let screen = screenIfCurrent(), let current = selection.current(in: icons),
              screen.frame.contains(current.frame) else { return false }
        activate(current.activationItem, screen)
        return true
    }

    override func cancelOperation(_ sender: Any?) { dismiss() }

    override func resignKey() {
        super.resignKey()
        dismiss()
    }

    func dismiss() {
        guard let icons else { return }
        let restore = isKeyWindow ? previousKey : nil
        previousKey = nil
        self.icons = nil
        if icons.panels.browser === self { icons.panels.browser = nil }
        (contentView as? CopyFocus)?.retire()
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

    init(_ selection: CopySelection, orientation: DockOrientation, bounds: NSRect, contrast: Bool) {
        self.contrast = contrast
        let name = selection.item.name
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
        setAccessibilityHelp((orientation == .bottom ? "左右" : "上下") + "方向键选择应用，回车打开，Esc 退出。")
    }

    required init?(coder: NSCoder) { nil }
    override var acceptsFirstResponder: Bool { true }

    func retire() {
        setAccessibilityElement(false)
        setAccessibilitySelected(false)
        setAccessibilityLabel(nil)
        setAccessibilityValue(nil)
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
