import AppKit
import Carbon.HIToolbox

/// 面板只借键盘。按下、移动和松手始终由原副本接收，不建立文件拖放会话。
final class PinOrganizer: DockPopoverPanel {
    private typealias C = PinOrderStyle
    private typealias L = MoveNoticeLayout
    private(set) weak var icons: IconsView?
    private weak var dock: DockWindow?
    private weak var previousKey: NSWindow?
    private let page: Int
    private var order: PinSetStore.CopyPinOrder
    private var origin: NSPoint
    private var saving = false
    private let guide: PinOrderGuide
    private let heading = NSTextField(labelWithString: "")
    private let hint = NSTextField(labelWithString: C.hint)
    private let scope = NSTextField(wrappingLabelWithString: C.scope)
    private let done = NSButton(title: C.done, target: nil, action: #selector(finish))
    var drag: PinDrag? { guide.drag }

    init?(icons: IconsView, order: PinSetStore.CopyPinOrder) {
        guard let dock = icons.window as? DockWindow, let track = icons.pinTrack(for: order) else { return nil }
        self.icons = icons
        self.dock = dock
        self.order = order
        page = icons.page
        origin = dock.frame.origin
        guide = PinOrderGuide(track: track)
        super.init(content: DockNoticeBackground())
        animationBehavior = .none
        heading.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        heading.lineBreakMode = .byTruncatingMiddle
        hint.lineBreakMode = .byTruncatingMiddle
        scope.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        scope.textColor = .secondaryLabelColor
        done.target = self
        done.keyEquivalent = "\r"
        done.setAccessibilityHelp(C.help)
        for view in [heading, hint, scope, done] { contentView?.addSubview(view) }
    }

    override var canBecomeKey: Bool { icons != nil }

    func show() {
        guard let icons, icons.organizer === self, arrange(in: icons) else { return dismiss() }
        previousKey = NSApp.keyWindow
        icons.addSubview(guide)
        makeKeyAndOrderFront(nil)
        guard isKeyWindow, makeFirstResponder(done) else { return dismiss() }
        NSAccessibility.post(element: done, notification: .focusedUIElementChanged)
    }

    private func arrange(in icons: IconsView) -> Bool {
        guard let dock, let screen = ScreenGeometry.screen(withID: dock.displayID),
              ScreenGeometry.displayKey(screen) == order.display else { return false }
        let anchor = dock.convertToScreen(icons.convert(guide.track.area, to: nil))
        guard !anchor.isEmpty, screen.frame.contains(anchor),
              let placement = PreviewPlacement(visible: screen.visibleFrame, anchor: anchor,
                                               orientation: guide.track.edge) else { return false }
        origin = dock.frame.origin
        guide.frame = icons.bounds
        appearance = icons.effectiveAppearance
        heading.stringValue = C.title + " · " + order.group.name
        let width = min(placement.region.width, C.maxWidth)
        let inner = width - 2 * L.horizontal
        let textWidth = inner - L.actionWidth - L.gap
        let line = ceil(heading.fittingSize.height)
        // 影响范围始终完整可见；短边把说明换到下一行，不挤掉退出按钮。
        let note = ceil(scope.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: inner,
                                                              height: placement.region.height)).height ?? 0)
        let height = 2 * (L.vertical + line + L.labelGap) + note
        guard height <= placement.region.height else { return false }
        setFrame(placement.frame(for: NSSize(width: width, height: height)), display: false)
        scope.frame = NSRect(x: L.horizontal, y: L.vertical, width: inner, height: note)
        hint.frame = NSRect(x: L.horizontal, y: scope.frame.maxY + L.labelGap, width: textWidth, height: line)
        heading.frame = hint.frame.offsetBy(dx: 0, dy: line + L.labelGap)
        let buttonHeight = done.fittingSize.height
        done.frame = NSRect(x: width - L.horizontal - L.actionWidth, y: hint.frame.maxY - buttonHeight / 2,
                            width: L.actionWidth, height: buttonHeight)
        return true
    }

    func invalidate() {
        // 本次保存成功会通过原模型同步重建图层。仅在回读后接手同一页的新顺序。
        if !saving { dismiss() }
    }

    func checkPreferences() {
        if !saving, icons?.pinOrder() != order { dismiss() }
    }

    private func source(for event: NSEvent) -> IconsView? {
        guard !saving, isVisible, isKeyWindow, let dock, event.window === dock, dock.copyStatus == .shown,
              let icons, icons.organizer === self, icons.window === dock, guide.superview === icons,
              icons.page == page, dock.frame.origin == origin, icons.pinTrack(for: order) == guide.track,
              dock.displayedPinSet == order.group.id, dock.settingsDisplayKey?() == order.display else { return nil }
        return icons
    }

    func begin(_ event: NSEvent, at point: NSPoint, index: Int?) {
        guard let icons = source(for: event), icons.pinOrder() == order else { return dismiss() }
        guide.clear()
        hint.stringValue = C.hint
        guard let index, order.visible.contains(index), guide.track.area.contains(point) else { return }
        guide.image = IconCache.image(for: icons.items[index])
        guide.drag = PinDrag(source: index, start: point)
    }

    func move(_ event: NSEvent, to point: NSPoint) {
        guard !saving, var drag else { return }
        guard event.window === dock else { return dismiss() }
        drag.update(point, in: guide.track)
        guide.drag = drag
        if let gap = drag.gap, let target = order.destination(from: drag.source, before: gap) {
            let first = order.firstSlot + 1 - order.visible.lowerBound
            hint.stringValue = "第 \(first + drag.source) 位 → 第 \(first + target) 位，松手保存"
        } else {
            hint.stringValue = drag.cancelled ? "已离开固定区，本次不移动" : "位置不变"
        }
    }

    func end(_ event: NSEvent, at point: NSPoint) {
        guard let drag else { return }
        guide.clear()
        hint.stringValue = C.hint
        guard let gap = drag.release(at: point, in: guide.track) else { return }
        guard let icons = source(for: event), let dock else { return dismiss() }
        saving = true
        let changed = icons.panels.pinSets.insert(order, from: drag.source, before: gap, on: order.display,
                                                 page: icons.items[icons.pageRange])
        saving = false
        guard icons.organizer === self, isVisible, isKeyWindow, dock.copyStatus == .shown,
              icons.page == page, let fresh = icons.pinOrder(), fresh.display == order.display,
              fresh.overrideID == order.overrideID, fresh.group.id == order.group.id, fresh.privacy == order.privacy,
              fresh.generation == (changed ? order.generation &+ 1 : order.generation),
              let track = icons.pinTrack(for: fresh) else { return dismiss() }
        order = fresh
        guide.track = track
        if !arrange(in: icons) { return dismiss() }
        if !changed {
            hint.stringValue = C.failed
            NSAccessibility.post(element: done, notification: .announcementRequested,
                                 userInfo: [.announcement: C.failed, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        }
    }

    @objc private func finish() { dismiss() }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.window === self, Int(event.keyCode) == kVK_Escape { return dismiss() }
        super.sendEvent(event)
    }

    override func cancelOperation(_ sender: Any?) { dismiss() }
    override func resignKey() {
        super.resignKey()
        dismiss()
    }

    func dismiss() {
        guard let icons else { return }
        let restore = isKeyWindow ? previousKey : nil
        self.icons = nil
        if icons.panels.organizer === self { icons.panels.organizer = nil }
        guide.clear()
        guide.removeFromSuperview()
        heading.stringValue = ""
        done.target = nil
        orderOut(nil)
        if NSApp.isActive, NSApp.keyWindow == nil, let restore, restore.isVisible { restore.makeKey() }
    }
}

/// 只绘制当前手势。图标、已有分隔和数字槽在保存前不挪动，也不把指针交给浮层。
private final class PinOrderGuide: NSView {
    var track: PinDropTrack { didSet { needsDisplay = true } }
    var drag: PinDrag? { didSet { needsDisplay = true } }
    var image: NSImage?

    init(track: PinDropTrack) {
        self.track = track
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func clear() {
        drag = nil
        image = nil
    }

    override func draw(_ dirtyRect: NSRect) {
        let radius = min(PreviewPanelConstants.cornerRadius, min(track.area.width, track.area.height) / 2)
        let strip = NSBezierPath(roundedRect: track.area.insetBy(dx: 1, dy: 1), xRadius: radius, yRadius: radius)
        NSColor.controlAccentColor.setStroke()
        strip.stroke()
        guard let drag, !drag.cancelled else { return }
        let tile = track.tiles[drag.source]
        let r = tile.width * CopyFocusStyle.radiusFraction
        let outline = NSBezierPath(roundedRect: tile, xRadius: r, yRadius: r)
        outline.lineWidth = CopyFocusStyle.ring
        outline.stroke()
        if let pointer = drag.pointer {
            let ghost = tile.offsetBy(dx: pointer.x - drag.start.x, dy: pointer.y - drag.start.y)
            image?.draw(in: ghost, from: .zero, operation: .sourceOver, fraction: PinOrderStyle.ghostAlpha)
        }
        guard let gap = drag.gap else { return }
        let line = track.line(before: gap)
        let end = PinOrderStyle.lineWidth / 2
        let mark = NSBezierPath(roundedRect: line, xRadius: end, yRadius: end)
        mark.lineWidth = CopyFocusStyle.ring
        NSColor.windowBackgroundColor.setStroke()
        mark.stroke()
        NSColor.controlAccentColor.setFill()
        mark.fill()
    }
}
