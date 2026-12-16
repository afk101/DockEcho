import AppKit

/// 只接收系统送来的拖放，不激活应用，也不拉起可编辑的暂存列表。
final class ShiftTrayTarget: DockNoticeBackground {
    private typealias C = ShiftTrayDefaults
    private weak var controller: ShiftTrayController?
    private let icon = NSImageView()
    private let title = NSTextField(labelWithString: C.invitation)
    private var identity: FileDragID?
    private var inside = false
    private var prepared = false
    private var submitted = false
    private(set) var targeted = false {
        didSet { if oldValue != targeted { updateFeedback() } }
    }

    init(controller: ShiftTrayController) {
        self.controller = controller
        super.init(frame: NSRect(origin: .zero, size: C.size))
        registerForDraggedTypes([.fileURL])
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        title.font = .preferredFont(forTextStyle: .headline)
        let hint = NSTextField(labelWithString: C.detail)
        hint.font = .preferredFont(forTextStyle: .callout)
        hint.textColor = .secondaryLabelColor
        let labels = NSStackView(views: [title, hint])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = FileTrayConstants.lineGap
        icon.symbolConfiguration = .init(pointSize: C.icon, weight: .medium)
        let row = NSStackView(views: [icon, labels])
        row.spacing = FileTrayConstants.gap
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([row.centerXAnchor.constraint(equalTo: centerXAnchor),
                                     row.centerYAnchor.constraint(equalTo: centerYAnchor)])
        updateFeedback()
    }

    required init?(coder: NSCoder) { fatalError("不支持归档") }

    /// 优先放在行进方向的侧后方。遇到屏边先翻转，最后才沿可见区收紧，始终让出指针。
    static func frame(near point: NSPoint, from previous: NSPoint, in visible: NSRect) -> NSRect? {
        let area = visible.insetBy(dx: C.edge, dy: C.edge)
        guard area.width >= C.size.width, area.height >= C.size.height else { return nil }
        let gap = C.pointerGap
        // 指针可能在菜单栏或程序坞内，落点要比间隙再往屏内退。
        let left = min(area.maxX - C.size.width, (point.x - gap - C.size.width).rounded(.down))
        let right = max(area.minX, (point.x + gap).rounded(.up))
        let below = min(area.maxY - C.size.height, (point.y - gap - C.size.height).rounded(.down))
        let above = max(area.minY, (point.y + gap).rounded(.up))
        let xs = point.x > previous.x ? [left, right] : [right, left]
        let ys = point.y > previous.y ? [below, above] : [above, below]
        let x = xs.first { $0 >= area.minX && $0 + C.size.width <= area.maxX }
        let y = ys.first { $0 >= area.minY && $0 + C.size.height <= area.maxY }
        guard x != nil || y != nil else { return nil }
        let origin = NSPoint(x: x ?? min(max(point.x - C.size.width / 2, area.minX), area.maxX - C.size.width),
                             y: y ?? min(max(point.y - C.size.height / 2, area.minY), area.maxY - C.size.height))
        return NSRect(origin: origin, size: C.size)
    }

    private func updateFeedback() {
        title.stringValue = targeted ? C.release : C.invitation
        icon.image = NSImage(systemSymbolName: targeted ? C.activeSymbol : FileTrayConstants.symbol,
                             accessibilityDescription: nil)
        icon.contentTintColor = targeted ? .controlAccentColor : .secondaryLabelColor
        setAccessibilityLabel(title.stringValue + "。" + C.detail)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: C.edge, dy: C.edge),
                                xRadius: FileTrayConstants.radius, yRadius: FileTrayConstants.radius)
        if !targeted { path.setLineDash(C.dash, count: C.dash.count, phase: 0) }
        path.lineWidth = targeted ? FileTrayConstants.dropBorderWidth : 1
        (targeted ? NSColor.controlAccentColor : NSColor.secondaryLabelColor).setStroke()
        path.stroke()
    }

    override func wantsPeriodicDraggingUpdates() -> Bool { true }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let id = FileDragID(sender)
        guard !submitted, identity == nil || identity == id, controller?.accepts(self, sender) == true else { return [] }
        identity = id
        inside = true
        return negotiate(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard inside, !submitted, identity == FileDragID(sender) else { return [] }
        guard controller?.accepts(self, sender) == true else { disarm(); return [] }
        return negotiate(sender)
    }

    private func negotiate(_ sender: NSDraggingInfo) -> NSDragOperation {
        let operation = FileDrop.referenceOperation(for: sender.draggingSourceOperationMask)
        targeted = !operation.isEmpty
        return targeted ? operation : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        if let sender, identity != FileDragID(sender) { return }
        disarm()
    }

    func disarm() {
        inside = false
        targeted = false
        prepared = false
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        if identity?.sequence == sender.draggingSequenceNumber,
           identity?.board == sender.draggingPasteboard.name { controller?.dismiss(self) }
    }

    private func matches(_ sender: NSDraggingInfo) -> Bool {
        targeted && identity == FileDragID(sender) && controller?.accepts(self, sender) == true &&
            !FileDrop.referenceOperation(for: sender.draggingSourceOperationMask).isEmpty
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        prepared = !submitted && matches(sender)
        return prepared
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard !submitted, prepared, matches(sender), let controller else { return false }
        submitted = true
        defer { controller.dismiss(self) }
        // 延迟提供者可能重入、改板或打开演示保护。只在本次投放读取，并在写入前复核。
        guard let urls = FileDrop.urls(from: sender.draggingPasteboard), matches(sender),
              let files = FileTrayItem.localReferences(urls), matches(sender) else { return false }
        controller.store.addVerified(files)
        return true
    }
}
