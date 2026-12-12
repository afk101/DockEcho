import AppKit
import Carbon.HIToolbox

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

    override func resignKey() {
        super.resignKey()
        content.table.endKeyboardNavigation()
        if content.isPreviewing { content.fileView.onClose?() }
    }

    static func frame(visible: NSRect, anchor: NSRect, edge: DockOrientation, count: Int,
                      previewing: Bool = false) -> NSRect? {
        let bounds = visible.insetBy(dx: C.margin, dy: C.margin)
        var left = bounds.minX, right = bounds.maxX, bottom = bounds.minY
        switch edge {
        case .bottom: bottom = max(bottom, anchor.maxY + C.margin)
        case .left: left = max(left, anchor.maxX + C.margin)
        case .right: right = min(right, anchor.minX - C.margin)
        }
        let width = min(previewing ? FolderFileLayout.width : C.width, right - left)
        let chrome = C.header + C.padding
        let capacity = Int((bounds.maxY - bottom - chrome) / C.row)
        guard width >= C.minimumWidth, capacity > 0 else { return nil }
        let rows = min(previewing ? C.visibleRows : max(count, 1), C.visibleRows, capacity)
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
    private let keyboard = FolderButton(symbol: "keyboard", label: "用键盘浏览")
    let scroll = NSScrollView()
    let table = FolderPreviewTable()
    let fileView = FolderFileView()
    var isPreviewing: Bool { !fileView.isHidden }
    var onPreview: (() -> Void)?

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
        fileView.isHidden = true
        table.onPreviewKey = { [weak self] event in self?.handlePreviewKey(event) ?? false }
        keyboard.target = self
        keyboard.action = #selector(focusList)
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = false
        scroll.documentView = table
        table.onUnavailable = { [weak self] in self?.caption.stringValue = "项目已移走或不可用" }
        [title, caption, keyboard, message, scroll, fileView].forEach { addSubview($0) }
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
        if isPreviewing {
            // Do not resize, hide or rebuild the first-responder list while inspecting a file.
            fileView.frame = bounds
            return
        }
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

    func show(folder: URL, items: [URL]?, sort: FolderSort, previewFiles: Bool = false) {
        setPreviewing(false)
        let space = previewFiles ? "空格预览，" : ""
        keyboard.toolTip = "用键盘浏览：方向键选择，\(space)回车打开，⌘ 回车在访达中显示，Esc 关闭"
        table.setAccessibilityHelp(keyboard.toolTip)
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

    func setPreviewing(_ visible: Bool) {
        fileView.reset()
        fileView.isHidden = !visible
        title.isHidden = visible
        caption.isHidden = visible
        keyboard.isHidden = visible || scroll.isHidden
        scroll.alphaValue = visible ? 0 : 1
        needsLayout = true
    }

    func clear() {
        setPreviewing(false)
        title.stringValue = ""
        title.toolTip = nil
        caption.stringValue = ""
        message.stringValue = ""
        table.replace(with: [])
    }

    @objc private func focusList() { table.beginKeyboardNavigation() }

    private func handlePreviewKey(_ event: NSEvent) -> Bool {
        let key = Int(event.keyCode)
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if isPreviewing, key == kVK_ANSI_Equal, modifiers == [.shift] {
            fileView.zoom(inward: true)
            return true
        }
        guard modifiers.isEmpty else { return false }
        if key == kVK_Space, !event.modifierFlags.contains(.function), let onPreview {
            if !event.isARepeat, table.selectedRow >= 0 { onPreview() }
            return true
        }
        guard isPreviewing else { return false }
        switch key {
        case kVK_Escape: fileView.onClose?()
        case kVK_LeftArrow, kVK_RightArrow: fileView.turnPage(by: key == kVK_LeftArrow ? -1 : 1)
        case kVK_ANSI_Minus, kVK_ANSI_Equal: fileView.zoom(inward: key == kVK_ANSI_Equal)
        default: return false
        }
        return true
    }
}
