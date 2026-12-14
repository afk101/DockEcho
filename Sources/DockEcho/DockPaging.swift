import AppKit

/// 只分割完成隐私和本屏筛选后的序列。保留原下标，翻页控件不占图标或固定槽。
struct DockPages {
    let ranges: [Range<Int>]
    var usesMore: Bool { ranges.isEmpty }
    var overflows: Bool { ranges.count != 1 }

    init(_ items: [DockItem], metrics: DockMetrics, available: CGFloat) {
        let gap = metrics.spacing
        // 两端可收起底板留白，不能挤掉图标或它们各自拥有的半个间距。
        let cells = metrics.shelfLength(items) - 2 * metrics.hPad + gap
        let tolerance = available.ulp * CGFloat(items.count + 1)
        guard cells - available > tolerance, items.contains(where: \.isTile) else {
            ranges = [items.indices]
            return
        }
        let space = available - DockPaging.length
        guard space + tolerance >= metrics.base + gap else { ranges = []; return }
        var pages = [Range<Int>]()
        var start = 0
        var used: CGFloat = 0
        for i in items.indices {
            let cell = metrics.width(of: items[i]) + gap
            // 和所属应用一起试放；换页后不画页首分隔，也不扣留上一页的空间。
            let extra = metrics.pinGap(before: items[i], at: i - start)
            if used + extra + cell - space > tolerance {
                pages.append(start..<i)
                start = i
                used = 0
            } else {
                used += extra
            }
            used += cell
        }
        pages.append(start..<items.count)
        // 不让连续空位或孤立分隔符成为只有留白的一页。
        ranges = pages.filter { items[$0].contains(where: \.isTile) }
    }
}

/// 单独的原生按钮区。翻页不借用图标的滚轮、菜单、拖放或双击识别器。
final class DockPageControls: NSView {
    // 翻页会在同一次按压中注销旧按钮；返回实际派发结果，不再询问已离开窗口的控件。
    private final class Button: NSButton {
        override func accessibilityPerformPress() -> Bool {
            guard isEnabled, !isHiddenOrHasHiddenAncestor, let action, let target else { return false }
            return sendAction(action, to: target)
        }
    }

    private weak var icons: IconsView?
    private var vertical = false
    private var position = ""
    private var count = ""
    private var contrast = false

    func retire() {
        isHidden = true
        for case let button as NSButton in subviews {
            button.isEnabled = false
            button.setAccessibilityElement(false)
            button.target = nil
            button.action = nil
            button.removeFromSuperview()
        }
    }

    func configure(_ icons: IconsView) {
        retire()
        guard icons.pages.overflows else { return }
        self.icons = icons
        vertical = icons.metrics.orientation != .bottom
        contrast = icons.increasedContrast
        isHidden = false
        let page = icons.page
        let total = icons.pages.ranges.count
        if icons.pages.usesMore {
            addButton(DockPaging.more, step: 0, symbol: nil, enabled: true)
        } else {
            position = String(page + 1)
            count = String(total)
            let detail = "，第 \(position) 页，共 \(count) 页"
            addButton("上一页" + detail, step: -1, symbol: vertical ? "chevron.up" : "chevron.left", enabled: page > 0)
            addButton("下一页" + detail, step: 1, symbol: vertical ? "chevron.down" : "chevron.right", enabled: page + 1 < total)
        }
        needsLayout = true
        needsDisplay = true
    }

    private func addButton(_ label: String, step: Int, symbol: String?, enabled: Bool) {
        let button = Button(title: symbol == nil ? DockPaging.more : "", target: self, action: #selector(press(_:)))
        button.tag = step
        button.setAccessibilityElement(true)
        button.setAccessibilityRole(.button)
        button.setAccessibilityLabel(label)
        button.toolTip = label
        button.isBordered = false
        button.setButtonType(.momentaryChange)
        button.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium)
        if let symbol {
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            button.imagePosition = .imageOnly
            if enabled { button.contentTintColor = .labelColor }
        }
        button.isEnabled = enabled
        addSubview(button)
    }

    @objc private func press(_ button: NSButton) {
        guard button.superview === self, button.isEnabled, !isHidden, let icons else { return }
        if button.tag == 0 { icons.showMore() }
        else { icons.turnPage(to: icons.page + button.tag) }
    }

    override func layout() {
        super.layout()
        for case let button as NSButton in subviews {
            if button.tag == 0 {
                button.frame = bounds
                button.title = vertical && bounds.height >= DockPaging.label ? "更\n多"
                    : bounds.width >= DockPaging.label ? DockPaging.more : "…"
            } else {
                let edge: CGRectEdge = vertical ? (button.tag < 0 ? .maxYEdge : .minYEdge) : (button.tag < 0 ? .minXEdge : .maxXEdge)
                button.frame = bounds.divided(atDistance: DockPaging.button, from: edge).slice
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let radius = min(bounds.width, bounds.height) / 2
        let surface = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: radius, yRadius: radius)
        NSColor.controlBackgroundColor.setFill()
        surface.fill()
        (contrast ? NSColor.labelColor : NSColor.separatorColor).setStroke()
        surface.stroke()
        guard icons?.pages.usesMore == false else { return }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: DockPaging.digit, weight: .medium),
            .foregroundColor: NSColor.labelColor
        ]
        func draw(_ value: String, offset: CGFloat) {
            let text = NSAttributedString(string: value, attributes: attributes)
            let size = text.size()
            let scale = min(1, (vertical ? bounds.width : DockPaging.label) / size.width)
            NSGraphicsContext.saveGraphicsState()
            let transform = NSAffineTransform()
            transform.translateX(by: bounds.midX, yBy: bounds.midY + offset)
            transform.scale(by: scale)
            transform.concat()
            text.draw(at: NSPoint(x: -size.width / 2, y: -size.height / 2))
            NSGraphicsContext.restoreGraphicsState()
        }
        if vertical {
            draw(position, offset: DockPaging.label / 4)
            draw(count, offset: -DockPaging.label / 4)
            NSColor.labelColor.setFill()
            NSRect(x: bounds.width / 4, y: bounds.midY, width: bounds.width / 2, height: 1).fill()
        } else {
            draw(position + "/" + count, offset: 0)
        }
    }
}
