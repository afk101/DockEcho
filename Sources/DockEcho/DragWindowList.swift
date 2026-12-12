import AppKit

/// One non-key drag destination. The miniature outlines show geometry, never window pixels.
final class DragWindowList: NSView {
    private typealias L = DragWindowLayout
    enum Hit: Equatable { case window(Int), page(Int) }
    var onUpdate: ((NSDraggingInfo, Hit?) -> Void)?
    var onCancel: ((NSDraggingInfo?) -> Void)?
    private(set) var rows: [DragWindowRow]
    private var name: String
    private let display: NSRect
    private let capacity: Int
    private var page = 0
    private var pages: Int { (rows.count + capacity - 1) / capacity }
    private var visible: Range<Int> { page * capacity ..< min((page + 1) * capacity, rows.count) }
    var hovered: Hit? { didSet { if oldValue != hovered { needsDisplay = true } } }

    override var isFlipped: Bool { true }

    init?(app: String, display: NSRect, rows: [DragWindowRow], available: NSSize) {
        let count = min(rows.count, L.maxRows, Int((available.height - L.header - L.footer) / L.row))
        capacity = max(1, count)
        self.rows = rows
        self.display = display
        name = app
        super.init(frame: .zero)
        guard count > 0, available.width >= L.minimumWidth, !display.isEmpty else { return nil }
        setFrameSize(NSSize(width: min(available.width, L.width), height: L.header + CGFloat(count) * L.row + L.footer))
        registerForDraggedTypes([.fileURL])
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("本屏窗口。拖动时停留唤起，松开取消。这里不接收文件。")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func clear() {
        onUpdate = nil
        onCancel = nil
        rows = []
        name = ""
        page = 0
        hovered = nil
        needsDisplay = true
    }

    func turn(to index: Int) {
        guard (0..<pages).contains(index) else { return }
        page = index
        hovered = nil
        needsDisplay = true
    }

    func rowFrame(_ index: Int) -> NSRect {
        NSRect(x: L.inset, y: L.header + CGFloat(index - visible.lowerBound) * L.row,
               width: bounds.width - 2 * L.inset, height: L.row)
    }

    private func arrow(next: Bool) -> NSRect {
        let x = bounds.width - L.inset - L.badge
        return NSRect(x: next ? x : x - L.badge - L.pageWidth, y: (L.header - L.badge) / 2,
                      width: L.badge, height: L.badge)
    }

    func hit(at point: NSPoint) -> Hit? {
        if page > 0, arrow(next: false).contains(point) { return .page(page - 1) }
        if page + 1 < pages, arrow(next: true).contains(point) { return .page(page + 1) }
        return visible.first { rowFrame($0).contains(point) }.map(Hit.window)
    }

    override func wantsPeriodicDraggingUpdates() -> Bool { true }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        onUpdate?(sender, hit(at: convert(sender.draggingLocation, from: nil)))
        return []
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { onCancel?(sender) }
    override func draggingEnded(_ sender: NSDraggingInfo) { onCancel?(sender) }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { onCancel?(sender); return false }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { onCancel?(sender); return false }

    override func draw(_ dirtyRect: NSRect) {
        let shell = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
                                 xRadius: PreviewPanelConstants.cornerRadius, yRadius: PreviewPanelConstants.cornerRadius)
        NSColor.windowBackgroundColor.setFill()
        shell.fill()
        NSColor.separatorColor.setStroke()
        shell.stroke()
        guard !rows.isEmpty else { return }
        drawHeader()
        for index in visible { drawRow(index) }
        let footer = NSRect(x: L.inset, y: bounds.height - L.footer, width: bounds.width - 2 * L.inset, height: L.footer)
        let hint: String
        switch hovered {
        case .window: hint = "继续按住唤起窗口，松开取消"
        case .page: hint = "继续停留翻页，移开取消"
        case nil: hint = "停在窗口上唤起，松开取消"
        }
        text(hint + " · 不接收文件", in: footer, style: .callout, color: .secondaryLabelColor, alignment: .center)
    }

    private func drawHeader() {
        let count = NSRect(x: bounds.width - L.inset - 2 * L.badge - L.pageWidth, y: 0,
                           width: 2 * L.badge + L.pageWidth, height: L.header)
        let title = NSRect(x: 2 * L.inset, y: 0, width: count.minX - 3 * L.inset, height: L.header)
        text(name, in: title, style: .headline)
        if pages > 1 {
            text("\(page + 1) / \(pages)", in: count, style: .callout, color: .secondaryLabelColor, alignment: .center)
            for next in [false, true] {
                let target = page + (next ? 1 : -1)
                let rect = arrow(next: next)
                let active = hovered == .page(target)
                if active { highlight(rect) }
                let tint: NSColor = (0..<pages).contains(target) ? .labelColor : .disabledControlTextColor
                text(next ? "›" : "‹", in: rect, style: .title2, color: active ? .selectedMenuItemTextColor : tint,
                     alignment: .center)
            }
        } else {
            text("本屏 \(rows.count) 个窗口", in: count.insetBy(dx: L.inset, dy: 0),
                 style: .callout, color: .secondaryLabelColor, alignment: .right)
        }
    }

    private func drawRow(_ index: Int) {
        let rect = rowFrame(index)
        let active = hovered == .window(index)
        if active { highlight(rect.insetBy(dx: 0, dy: 1)) }
        let row = rows[index]
        let label: NSColor = active ? .selectedMenuItemTextColor : .labelColor
        let badge = NSRect(x: rect.minX, y: rect.minY, width: L.badge, height: rect.height)
        text("\(index + 1)", in: badge, style: .callout, color: active ? label : .secondaryLabelColor, alignment: .center)
        let map = NSRect(x: badge.maxX, y: rect.midY - L.map.height / 2, width: L.map.width, height: L.map.height)
        label.withAlphaComponent(0.4).setStroke()
        NSBezierPath(roundedRect: map, xRadius: 3, yRadius: 3).stroke()
        let box = map.insetBy(dx: 2, dy: 2)
        let sx = box.width / display.width, sy = box.height / display.height
        let region = NSRect(x: box.minX + (row.frame.minX - display.minX) * sx,
                            y: box.minY + (display.maxY - row.frame.maxY) * sy,
                            width: row.frame.width * sx, height: row.frame.height * sy)
        (active ? label : NSColor.controlAccentColor).setFill()
        NSBezierPath(roundedRect: region, xRadius: 1, yRadius: 1).fill()
        let title = NSRect(x: map.maxX + L.inset, y: rect.minY, width: rect.maxX - map.maxX - 2 * L.inset, height: rect.height)
        text(row.window.title.isEmpty ? "无标题窗口" : row.window.title, in: title, style: .body, color: label)
    }

    private func highlight(_ rect: NSRect) {
        NSColor.selectedContentBackgroundColor.setFill()
        NSBezierPath(roundedRect: rect, xRadius: L.radius, yRadius: L.radius).fill()
    }

    private func text(_ string: String, in rect: NSRect, style: NSFont.TextStyle,
                      color: NSColor = .labelColor, alignment: NSTextAlignment = .left) {
        let font = NSFont.preferredFont(forTextStyle: style)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        paragraph.lineBreakMode = .byTruncatingTail
        let height = ceil(font.ascender - font.descender + font.leading)
        let line = rect.insetBy(dx: 0, dy: (rect.height - height) / 2)
        (string as NSString).draw(in: line, withAttributes: [.font: font, .paragraphStyle: paragraph, .foregroundColor: color])
    }
}
