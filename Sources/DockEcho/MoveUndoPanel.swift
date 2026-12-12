import AppKit

private extension MoveUndo.Notice {
    var text: (symbol: String, heading: String, detail: String) {
        switch self {
        case .available: return ("rectangle.on.rectangle", "窗口已移到此屏幕", "可恢复原位置和大小")
        case .restored: return ("checkmark.circle", "已撤销跨屏移动", "已恢复原位置和大小")
        case .expired: return ("clock", "撤销已过期", "已超过设置的撤销时限")
        case .invalidDisplay: return ("display", "撤销已失效", "原屏幕已断开或可用区域已改变")
        case .invalidWindow: return ("macwindow", "撤销已失效", "窗口已变化或无法访问")
        case .rejected: return ("exclamationmark.circle", "未能完整恢复", "请检查窗口的位置和大小")
        }
    }
}

private final class UndoButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Opaque semantic colors also work with Reduce Transparency. No desktop sampling or animation.
private final class MoveNoticeBackground: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let radius = PreviewPanelConstants.cornerRadius
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
        NSColor.windowBackgroundColor.setFill()
        path.fill()
        NSColor.separatorColor.setStroke()
        path.stroke()
    }
}

final class MoveUndoPanel: DockPopoverPanel {
    private typealias C = MoveNoticeLayout
    private let onUndo: () -> Void
    private(set) var button: NSButton?

    init(notice: MoveUndo.Notice, undo: @escaping (UInt64) -> Void) {
        let text = notice.text
        let heading = NSTextField(labelWithString: text.heading)
        heading.font = NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        let detail = NSTextField(labelWithString: text.detail)
        detail.font = NSFont.preferredFont(forTextStyle: .callout)
        detail.textColor = .secondaryLabelColor
        let labels = NSStackView(views: [heading, detail])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = C.labelGap
        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: text.symbol, accessibilityDescription: nil)
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.contentTintColor = .controlAccentColor
        icon.widthAnchor.constraint(equalToConstant: C.icon).isActive = true
        icon.heightAnchor.constraint(equalToConstant: C.icon).isActive = true
        let row = NSStackView(views: [icon, labels])
        row.spacing = C.gap
        row.alignment = .centerY
        if case .available(let number) = notice {
            let action = UndoButton(title: "撤销", target: nil, action: #selector(pressed))
            action.setAccessibilityLabel(C.menuTitle)
            action.widthAnchor.constraint(greaterThanOrEqualToConstant: C.actionWidth).isActive = true
            row.addArrangedSubview(action)
            button = action
            onUndo = { undo(number) }
        } else {
            onUndo = {}
        }
        let background = MoveNoticeBackground()
        super.init(content: background)
        animationBehavior = .none
        collectionBehavior = [.stationary, .ignoresCycle]
        ignoresMouseEvents = button == nil
        button?.target = self
        let size = row.fittingSize
        setContentSize(NSSize(width: ceil(size.width) + C.horizontal * 2,
                              height: ceil(size.height) + C.vertical * 2))
        row.frame = background.bounds.insetBy(dx: C.horizontal, dy: C.vertical)
        background.addSubview(row)
    }

    @objc private func pressed() { onUndo() }

    func place(in visible: NSRect) -> Bool {
        let origin = NSPoint(x: floor(visible.midX - frame.width / 2), y: visible.maxY - C.edge - frame.height)
        let rect = NSRect(origin: origin, size: frame.size)
        guard visible.contains(rect) else { return false }
        setFrame(rect, display: false)
        return true
    }
}
