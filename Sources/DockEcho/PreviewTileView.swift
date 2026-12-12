import AppKit

/// One window: thumbnail (or the app icon until it arrives), title, close button on hover.
final class PreviewTileView: NSView {
    private typealias C = PreviewPanelConstants
    let info: WindowInfo
    var onSelect: ((Bool) -> Void)?
    var onCommand: ((PreviewCommand) -> Void)?
    weak var menuDelegate: NSMenuDelegate?
    var pinMenu: PreviewPinMenu?
    var preparePair: WindowPairController.Prepare?

    private let isList: Bool
    private let thumb = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let caption = NSTextField(labelWithString: "")
    private let closeButton = FirstMouseButton()
    private let menuButton = FirstMouseButton()
    private var hasThumbnail = false
    private var hovering = false { didSet { updateHover() } }

    init(info: WindowInfo, display: String, placeholder: NSImage, isList: Bool) {
        self.info = info
        self.isList = isList
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = C.tileRadius
        layer?.cornerCurve = .continuous

        thumb.image = placeholder
        thumb.imageScaling = .scaleProportionallyUpOrDown
        thumb.alphaValue = info.isMinimized ? 0.55 : 1
        addSubview(thumb)

        title.stringValue = info.title.isEmpty ? "未命名窗口" : info.title
        title.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        title.lineBreakMode = .byTruncatingMiddle
        caption.stringValue = info.isMinimized ? "\(display) · 已最小化" : display
        caption.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        caption.textColor = .labelColor
        caption.alphaValue = C.captionOpacity
        caption.lineBreakMode = .byTruncatingMiddle
        for field in [title, caption] {
            field.alignment = isList ? .left : .center
            field.maximumNumberOfLines = 1
            addSubview(field)
        }
        toolTip = "\(title.stringValue)\n\(caption.stringValue)"
        setAccessibilityLabel(toolTip)
        setAccessibilityRole(.button)
        setAccessibilityElement(true)

        configure(closeButton, symbol: "xmark.circle.fill", label: "关闭窗口", action: #selector(closeClicked))
        configure(menuButton, symbol: "ellipsis.circle", label: "窗口操作", action: #selector(showMenu))
        updateHover()
    }

    private func configure(_ button: NSButton, symbol: String, label: String, action: Selector) {
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.contentTintColor = .labelColor
        button.toolTip = label
        button.target = self
        button.action = action
        button.wantsLayer = true
        button.layer?.cornerRadius = C.buttonSide / 2
        addSubview(button)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func retire() {
        onSelect = nil
        onCommand = nil
        pinMenu = nil
        preparePair = nil
        menuDelegate = nil
        toolTip = nil
        setAccessibilityLabel(nil)
        title.stringValue = ""
        caption.stringValue = ""
        thumb.image = nil
    }

    func setThumbnail(_ image: CGImage) {
        guard !isList, !info.isMinimized else { return }
        thumb.image = NSImage(cgImage: image, size: .zero)
        hasThumbnail = true
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let inset = C.tileInset
        let x = isList ? 2 * inset + C.iconSide : inset
        let y = isList ? (bounds.height - C.titleHeight - C.captionHeight) / 2 : inset
        let textWidth = bounds.width - x - inset - (isList ? C.buttonSide : 0)
        title.frame = NSRect(x: x, y: y + C.captionHeight, width: textWidth, height: C.titleHeight)
        caption.frame = NSRect(x: x, y: y, width: textWidth, height: C.captionHeight)
        let area = NSRect(x: inset, y: C.tileFooter, width: bounds.width - 2 * inset,
                          height: max(0, bounds.height - C.tileFooter - inset))
        if isList {
            thumb.frame = NSRect(x: inset, y: bounds.midY - C.iconSide / 2, width: C.iconSide, height: C.iconSide)
        } else if hasThumbnail {
            thumb.frame = area
        } else {
            let side = min(C.fallbackSide, area.height)
            thumb.frame = NSRect(x: area.midX - side / 2, y: area.midY - side / 2, width: side, height: side)
        }
        menuButton.frame = NSRect(x: bounds.maxX - C.buttonSide,
                                  y: isList ? bounds.midY - C.buttonSide / 2 : bounds.height - C.buttonSide,
                                  width: C.buttonSide, height: C.buttonSide)
        closeButton.frame = NSRect(x: 0, y: bounds.height - C.buttonSide, width: C.buttonSide, height: C.buttonSide)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return hit is NSButton ? hit : self
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { updateHover(pressed: true) }

    override func mouseUp(with event: NSEvent) {
        updateHover()
        if visibleRect.contains(convert(event.locationInWindow, from: nil)) {
            onSelect?(event.modifierFlags.contains(.option))
        }
    }

    override func accessibilityPerformPress() -> Bool {
        onSelect?(false)
        return true
    }

    override func menu(for event: NSEvent) -> NSMenu? { windowMenu() }

    @objc private func showMenu() {
        windowMenu().popUp(positioning: nil, at: NSPoint(x: menuButton.frame.minX, y: menuButton.frame.minY), in: self)
    }

    @objc private func closeClicked() { onCommand?(.close) }

    private func updateHover(pressed: Bool = false) {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let color = NSColor.controlAccentColor.withAlphaComponent(pressed ? 0.24 : 0.13)
            layer?.backgroundColor = hovering || pressed ? color.cgColor : nil
            for button in [closeButton, menuButton] {
                button.layer?.backgroundColor = isList ? nil : NSColor.controlBackgroundColor.cgColor
            }
        }
        closeButton.isHidden = !hovering || isList
        menuButton.isHidden = !hovering && !isList
    }
}

/// A button that reacts to the first click even though its panel never becomes key.
final class FirstMouseButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
