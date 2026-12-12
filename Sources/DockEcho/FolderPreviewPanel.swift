import AppKit

final class FolderPreviewPanel: DockPopoverPanel {
    private typealias C = FolderPanelMetrics
    let content = FolderPreviewView()

    init() {
        super.init(content: content)
        // Hover never takes keyboard focus. Only the explicit keyboard button requests it.
        becomesKeyOnlyIfNeeded = true
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { true }

    static func frame(visible: NSRect, anchor: NSRect, edge: DockOrientation, count: Int) -> NSRect? {
        let bounds = visible.insetBy(dx: C.margin, dy: C.margin)
        var left = bounds.minX, right = bounds.maxX, bottom = bounds.minY
        switch edge {
        case .bottom: bottom = max(bottom, anchor.maxY + C.margin)
        case .left: left = max(left, anchor.maxX + C.margin)
        case .right: right = min(right, anchor.minX - C.margin)
        }
        let width = min(C.width, right - left)
        let chrome = C.header + C.padding
        let capacity = Int((bounds.maxY - bottom - chrome) / C.row)
        guard width >= C.minimumWidth, capacity > 0 else { return nil }
        let rows = min(max(count, 1), C.visibleRows, capacity)
        let height = chrome + CGFloat(rows) * C.row
        let x = edge == .bottom ? min(max(anchor.midX - width / 2, left), right - width)
            : (edge == .left ? left : right - width)
        let y = edge == .bottom ? bottom : min(max(anchor.midY - height / 2, bottom), bounds.maxY - height)
        return NSRect(x: x, y: y, width: width, height: height)
    }
}

final class FolderPreviewView: NSVisualEffectView {
    private typealias C = FolderPanelMetrics
    private let title = NSTextField(labelWithString: "")
    private let caption = NSTextField(labelWithString: "")
    private let message = NSTextField(labelWithString: "")
    private let keyboard = NSButton()
    let scroll = NSScrollView()
    let table = FolderPreviewTable()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        material = .popover
        blendingMode = .behindWindow
        state = .active
        applyDockPopoverCorners()
        layer?.cornerCurve = .continuous
        title.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        title.lineBreakMode = .byTruncatingMiddle
        caption.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        caption.textColor = .secondaryLabelColor
        message.textColor = .secondaryLabelColor
        message.alignment = .center
        keyboard.image = NSImage(systemSymbolName: "keyboard", accessibilityDescription: "用键盘浏览")
        keyboard.isBordered = false
        keyboard.toolTip = "用键盘浏览：方向键选择，回车打开，⌘ 回车在访达中显示，Esc 关闭"
        keyboard.target = self
        keyboard.action = #selector(focusList)
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = false
        scroll.documentView = table
        [title, caption, keyboard, message, scroll].forEach { addSubview($0) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.borderColor = NSColor.separatorColor.cgColor
            layer?.backgroundColor = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
                ? NSColor.windowBackgroundColor.cgColor : nil
        }
    }

    override func layout() {
        super.layout()
        let top = bounds.height - C.header
        let center = top + C.header / 2
        let inset = 2 * C.padding
        keyboard.frame = NSRect(x: bounds.width - inset - C.button, y: center - C.button / 2,
                                width: C.button, height: C.button)
        let labelWidth = max(0, keyboard.frame.minX - inset - C.padding)
        let baseline = center + (C.caption - C.title) / 2
        title.frame = NSRect(x: inset, y: baseline, width: labelWidth, height: C.title)
        caption.frame = NSRect(x: inset, y: baseline - C.caption, width: labelWidth, height: C.caption)
        message.frame = NSRect(x: C.padding, y: (top + C.padding - C.title) / 2,
                               width: bounds.width - inset, height: C.title)
        scroll.frame = NSRect(x: C.padding, y: C.padding, width: bounds.width - inset, height: max(0, top - C.padding))
        scroll.hasVerticalScroller = CGFloat(table.numberOfRows) * C.row > scroll.frame.height
        scroll.verticalScroller?.controlSize = .small
        table.tableColumns.first?.width = scroll.contentSize.width
    }

    func show(folder: URL, items: [URL]?, sort: FolderSort) {
        title.stringValue = folder.lastPathComponent
        title.toolTip = folder.path
        caption.stringValue = items.map { "\($0.count) 项 · \(sort.title)" } ?? "文件夹"
        message.stringValue = items == nil ? "无法读取此文件夹" : "没有可显示的项目"
        table.replace(with: items ?? [])
        scroll.isHidden = table.numberOfRows == 0
        keyboard.isHidden = scroll.isHidden
        message.isHidden = !scroll.isHidden
        needsLayout = true
    }

    func clear() {
        title.stringValue = ""
        title.toolTip = nil
        caption.stringValue = ""
        message.stringValue = ""
        table.replace(with: [])
    }

    @objc private func focusList() {
        window?.makeKey()
        window?.makeFirstResponder(table)
        if table.selectedRow < 0 { table.selectVisibleRow() }
    }
}
