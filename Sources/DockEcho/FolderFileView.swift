import AppKit

/// In-panel, read-only preview. The file list remains first responder behind this surface.
final class FolderFileView: NSView {
    private typealias C = FolderPanelMetrics
    private typealias F = FolderFileLayout
    let title = NSTextField(labelWithString: "")
    let image = NSImageView()
    let scroll = NSScrollView()
    private let hint = NSTextField(labelWithString: "")
    private let message = NSTextField(labelWithString: "")
    private let pageNumber = NSTextField(labelWithString: "")
    private let close = FolderButton(symbol: "xmark", label: "返回文件列表（空格或 Esc）")
    private let smaller = FolderButton(symbol: "minus.magnifyingglass", label: "缩小（−）")
    private let larger = FolderButton(symbol: "plus.magnifyingglass", label: "放大（+）")
    private let previous = FolderButton(symbol: "chevron.left", label: "上一页（←）")
    private let next = FolderButton(symbol: "chevron.right", label: "下一页（→）")
    private var page = 1
    private var count = 0
    var onClose: (() -> Void)?
    var onPage: ((Int) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        title.lineBreakMode = .byTruncatingMiddle
        title.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        hint.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        hint.textColor = .secondaryLabelColor
        pageNumber.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        pageNumber.alignment = .center
        message.alignment = .center
        message.textColor = .secondaryLabelColor
        for button in [close, smaller, larger, previous, next] {
            button.refusesFirstResponder = true
            button.target = self
            button.action = #selector(usePreviewControl(_:))
            addSubview(button)
        }
        image.isEditable = false
        image.allowsCutCopyPaste = false
        image.imageScaling = .scaleProportionallyUpOrDown
        scroll.drawsBackground = false
        scroll.documentView = image
        scroll.allowsMagnification = true
        scroll.minMagnification = 1
        scroll.maxMagnification = F.maximumZoom
        [scroll, title, hint, message, pageNumber].forEach { addSubview($0) }
        setAccessibilityHelp("上下键切换文件，左右键翻页，空格返回列表")
        reset()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func layout() {
        super.layout()
        let inset = C.padding
        let top = bounds.height - inset - C.button
        close.frame = NSRect(x: inset, y: top, width: C.button, height: C.button)
        larger.frame = NSRect(x: bounds.width - inset - C.button, y: top, width: C.button, height: C.button)
        smaller.frame = larger.frame.offsetBy(dx: -C.button, dy: 0)
        title.frame = NSRect(x: close.frame.maxX + inset, y: top + (C.button - C.title) / 2,
                             width: max(0, smaller.frame.minX - close.frame.maxX - inset * 2), height: C.title)
        let bodyHeight = max(0, bounds.height - F.header - inset)
        next.frame = NSRect(x: larger.frame.minX, y: top - C.button, width: C.button, height: C.button)
        pageNumber.frame = NSRect(x: next.frame.minX - F.pageNumberWidth, y: next.frame.midY - C.caption / 2,
                                  width: F.pageNumberWidth, height: C.caption)
        previous.frame = next.frame.offsetBy(dx: -F.pageNumberWidth - C.button, dy: 0)
        let hintWidth = (count > 1 ? previous.frame.minX : bounds.width) - title.frame.minX - inset
        hint.frame = NSRect(x: title.frame.minX, y: pageNumber.frame.minY, width: max(0, hintWidth), height: C.caption)
        hint.stringValue = "↑↓ 切换文件 · 空格返回"
        if hint.intrinsicContentSize.width > hintWidth { hint.stringValue = "↑↓ 切换" }
        hint.isHidden = hint.intrinsicContentSize.width > hintWidth
        scroll.frame = NSRect(x: inset, y: inset, width: bounds.width - inset * 2, height: bodyHeight)
        image.frame = NSRect(origin: .zero, size: scroll.frame.size)
        message.frame = NSRect(x: inset, y: scroll.frame.midY - C.title / 2,
                               width: scroll.frame.width, height: C.title)
    }

    func reset(_ status: String = "") {
        image.image = nil
        image.setAccessibilityLabel(nil)
        title.stringValue = ""
        title.toolTip = nil
        message.stringValue = status
        message.isHidden = status.isEmpty
        pageNumber.stringValue = ""
        count = 0
        scroll.magnification = 1
        scroll.isHidden = true
        smaller.isEnabled = false
        larger.isEnabled = false
        previous.isHidden = true
        next.isHidden = true
        pageNumber.isHidden = true
        needsLayout = true
    }

    func show(_ result: FolderFilePage, name: String, page: Int) {
        message.stringValue = ""
        message.isHidden = true
        title.stringValue = name
        title.toolTip = name
        self.page = page
        count = result.pageCount
        image.image = NSImage(cgImage: result.image, size: .zero)
        let description = count > 1 ? "\(name)，第 \(page) 页，共 \(count) 页" : name
        image.setAccessibilityLabel(description)
        scroll.isHidden = false
        smaller.isEnabled = true
        larger.isEnabled = true
        previous.isHidden = count <= 1
        next.isHidden = count <= 1
        previous.isEnabled = page > 1
        next.isEnabled = page < count
        pageNumber.isHidden = count <= 1
        pageNumber.stringValue = "\(page) / \(count)"
        needsLayout = true
        NSAccessibility.post(element: image, notification: .valueChanged)
    }

    func turnPage(by delta: Int) {
        let target = page + delta
        guard target > 0, target <= count else { return }
        onPage?(target)
    }

    func zoom(inward: Bool) {
        guard !scroll.isHidden else { return }
        let factor = inward ? F.zoomStep : 1 / F.zoomStep
        scroll.magnification = min(F.maximumZoom, max(1, scroll.magnification * factor))
    }

    @objc private func usePreviewControl(_ sender: NSButton) {
        if sender === close { onClose?() }
        else if sender === previous || sender === next { turnPage(by: sender === next ? 1 : -1) }
        else { zoom(inward: sender === larger) }
    }
}
