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

    convenience init(notice: MoveUndo.Notice, undo: @escaping (UInt64) -> Void) {
        if case .available(let number) = notice {
            self.init(text: notice.text, onUndo: { undo(number) })
        } else {
            self.init(text: notice.text)
        }
    }

    /// Reuse only the nonactivating view. Pairing has no undo ticket or action.
    convenience init?(pairResult: WindowPair.Result) {
        switch pairResult {
        case .placed: return nil
        case .unavailable: self.init(text: ("macwindow", "无法并排", "窗口、焦点或屏幕已变化，请重新预览"))
        case .rejected: self.init(text: ("exclamationmark.circle", "未能并排", "应用未接受新位置或大小"))
        case .restored: self.init(text: ("arrow.uturn.backward.circle", "未能并排", "已恢复本次改动的窗口"))
        case .incomplete: self.init(text: ("exclamationmark.triangle", "并排失败，未能完整恢复", "请检查两扇窗口的位置和大小"))
        }
    }

    /// The menu consumed the tile ticket; this nonactivating report offers no second action.
    convenience init(tileResult: WindowTile.Result) {
        switch tileResult {
        case .placed: self.init(text: ("checkmark.circle", "已还原平铺前大小与位置", "仅还原了这扇窗口"))
        case .unavailable: self.init(text: ("macwindow", "平铺还原已失效", "窗口已变化或无法访问"))
        case .rejected: self.init(text: ("exclamationmark.circle", "未能还原", "窗口仍在平铺位置"))
        case .incomplete: self.init(text: ("exclamationmark.triangle", "未能确认完整还原", "请检查窗口的大小和位置"))
        }
    }

    static func noPreviousWindow() -> MoveUndoPanel {
        MoveUndoPanel(text: ("arrow.uturn.backward.circle", "没有可切回的窗口", "请先在悬停预览中选择“在原屏切换”"))
    }

    /// A one-shot recovery report, never an undo offer.
    convenience init(recovery: OffscreenWindow.Result) {
        switch recovery {
        case .moved: self.init(text: ("checkmark.circle", "窗口已移回本屏", "已居中，大小不变"))
        case .resized: self.init(text: ("checkmark.circle", "窗口已移回本屏", "已缩小到本屏可用区域"))
        case .unavailable: self.init(text: ("macwindow", "未移动窗口", "窗口、屏幕或权限有变，请重新查找"))
        case .rejected: self.init(text: ("exclamationmark.triangle", "未能确认找回", "请检查窗口的位置和大小"))
        }
    }

    private init(text: (symbol: String, heading: String, detail: String), onUndo: (() -> Void)? = nil) {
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
        self.onUndo = onUndo ?? {}
        if onUndo != nil {
            let action = UndoButton(title: "撤销", target: nil, action: #selector(pressed))
            action.setAccessibilityLabel(C.menuTitle)
            action.widthAnchor.constraint(greaterThanOrEqualToConstant: C.actionWidth).isActive = true
            row.addArrangedSubview(action)
            button = action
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

    func place(in visible: NSRect, nearBottom: Bool = false) -> Bool {
        let y = nearBottom ? visible.minY + C.edge : visible.maxY - C.edge - frame.height
        let origin = NSPoint(x: floor(visible.midX - frame.width / 2), y: y)
        let rect = NSRect(origin: origin, size: frame.size)
        guard visible.contains(rect) else { return false }
        setFrame(rect, display: false)
        return true
    }
}
