import AppKit

/// One window: thumbnail (or the app icon until it arrives), title, close button on hover.
final class PreviewTileView: NSView {
    private typealias C = PreviewPanelConstants
    private(set) var info: WindowInfo
    var onSelect: ((Bool) -> Void)?
    var onCommand: ((PreviewCommand) -> Void)?
    weak var menuDelegate: NSMenuDelegate?
    var pinMenu: PreviewPinMenu?
    var preparePair: WindowPairController.Prepare?
    var tileUndoTicket: ((WindowInfo) -> UInt?)?

    var onMinimizeReveal: (() -> Void)?
    private let isList: Bool
    private let choosing: Bool
    private let display: String
    private var placeholder: NSImage?
    private let minimizeVisibility: PreviewMinimizeVisibility?
    private let minimizeButton: FirstMouseButton?
    private var pressedInButtonSlot = false
    var showsMinimizeButton: Bool { minimizeButton?.isHidden == false }
    private var clickLabel: NSTextField?
    private var alternateButton: FirstMouseButton?
    var hasCrossDisplayActions: Bool { alternateButton != nil }

    private let thumb = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let caption = NSTextField(labelWithString: "")
    private let closeButton = FirstMouseButton()
    private let menuButton = FirstMouseButton()
    private var hasThumbnail = false
    private var hovering = false { didSet { updateHover() } }
    private var keyboardEnabled = false

    init(info: WindowInfo, display: String, placeholder: NSImage, isList: Bool,
         minimizeVisibility: PreviewMinimizeVisibility? = nil, choosing: Bool = false,
         crossDisplayOriginalFirst: Bool? = nil) {
        self.info = info
        self.choosing = choosing
        // A display with no localized name leaves a trailing separator in the group label.
        self.display = display.hasSuffix(C.captionSeparator) ? String(display.dropLast(C.captionSeparator.count)) : display
        self.placeholder = placeholder
        self.minimizeVisibility = minimizeVisibility
        minimizeButton = minimizeVisibility == nil ? nil : FirstMouseButton()
        self.isList = isList
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = C.tileRadius
        layer?.cornerCurve = .continuous

        thumb.image = placeholder
        thumb.imageScaling = .scaleProportionallyUpOrDown
        addSubview(thumb)

        title.stringValue = info.title.isEmpty ? "未命名窗口" : info.title
        title.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        title.lineBreakMode = .byTruncatingMiddle
        caption.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        caption.textColor = .labelColor
        caption.alphaValue = C.captionOpacity
        caption.lineBreakMode = .byTruncatingMiddle
        for field in [title, caption] {
            field.alignment = isList ? .left : .center
            field.maximumNumberOfLines = 1
            addSubview(field)
        }
        setAccessibilityRole(.button)
        setAccessibilityElement(true)

        if !choosing {
            configure(closeButton, symbol: "xmark.circle.fill", label: "关闭窗口", action: #selector(closeClicked))
            configure(menuButton, symbol: "ellipsis.circle", label: "窗口操作", action: #selector(showMenu))
            if let original = crossDisplayOriginalFirst { configureCrossDisplay(original: original) }
        }
        if let minimizeButton {
            configure(minimizeButton, action: #selector(minimizeClicked))
            minimizeButton.isEnabled = false  // Wait for the live AX check.
        }
        updateWindowState()
        updateHover()
    }

    private func configureCrossDisplay(original: Bool) {
        let primary = original ? PreviewDefaults.switchInPlace : PreviewDefaults.moveHere
        let label = NSTextField(labelWithString: "单击\(primary)")
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium)
        label.maximumNumberOfLines = 1
        label.setAccessibilityElement(false) // The card itself announces the default action.
        addSubview(label)
        clickLabel = label
        caption.lineBreakMode = .byTruncatingTail // Preserve the display number on narrow cards.

        let button = FirstMouseButton()
        button.title = original ? PreviewDefaults.moveHere : PreviewDefaults.switchInPlace
        button.bezelStyle = .roundRect
        button.controlSize = .small
        button.target = self
        button.action = #selector(selectAlternate)
        button.setAccessibilityLabel("\(button.title)，\(title.stringValue)，\(display)")
        addSubview(button)
        alternateButton = button
    }

    private func configure(_ button: NSButton, symbol: String, label: String, action: Selector) {
        configure(button, action: action)
        setIcon(button, symbol: symbol, label: label)
    }

    private func setIcon(_ button: NSButton, symbol: String, label: String) {
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        button.toolTip = label
        button.setAccessibilityLabel(label)
    }

    private func configure(_ button: NSButton, action: Selector) {
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.contentTintColor = .labelColor
        button.target = self
        button.action = action
        button.wantsLayer = true
        button.layer?.cornerRadius = C.buttonSide / 2
        addSubview(button)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var acceptsFirstResponder: Bool { keyboardEnabled }

    func enableKeyboard(number: Int, total: Int) {
        keyboardEnabled = true
        // Put both identifiers first: narrow rows can lose the end of a long display name.
        let origin = display + (info.isMinimized ? C.captionSeparator + "已最小化" : "")
        caption.lineBreakMode = .byTruncatingTail
        caption.stringValue = "\(number)" + C.captionSeparator + origin
        setAccessibilityLabel("第 \(number) 个，共 \(total) 个，\(origin)，\(title.stringValue)")
        setAccessibilityHelp(CopyFocusStyle.listHelp)
        setAccessibilitySelected(false)
    }

    func setKeyboardSelection(_ selected: Bool, contrast: Bool) {
        setAccessibilitySelected(selected)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.borderWidth = selected ? (contrast ? CopyFocusStyle.prominentRing : CopyFocusStyle.ring) : 0
        updateHover()
        CATransaction.commit()
    }

    func retire() {
        if keyboardEnabled {
            keyboardEnabled = false
            setAccessibilitySelected(false)
            setAccessibilityHelp(nil)
            setAccessibilityElement(false)
        }
        onSelect = nil
        onCommand = nil
        onMinimizeReveal = nil
        minimizeButton?.isEnabled = false
        minimizeButton?.isHidden = true
        alternateButton?.isEnabled = false
        alternateButton?.isHidden = true
        alternateButton?.setAccessibilityLabel(nil)
        clickLabel?.stringValue = ""
        placeholder = nil
        pinMenu = nil
        preparePair = nil
        tileUndoTicket = nil
        menuDelegate = nil
        toolTip = nil
        setAccessibilityLabel(nil)
        title.stringValue = ""
        caption.stringValue = ""
        thumb.image = nil
    }

    private func updateWindowState() {
        thumb.alphaValue = info.isMinimized ? 0.55 : 1
        caption.stringValue = info.isMinimized ? display + C.captionSeparator + "已最小化" : display
        if choosing, info.windowID != 0 { caption.stringValue += C.captionSeparator + "#\(info.windowID)" }
        toolTip = "\(title.stringValue)\n\(caption.stringValue)"
        if let clickLabel, let alternateButton {
            clickLabel.isHidden = info.isMinimized
            alternateButton.isHidden = info.isMinimized
            if !info.isMinimized {
                toolTip? += "\n\(clickLabel.stringValue)，Option 单击\(alternateButton.title)"
            }
        }
        setAccessibilityLabel(toolTip)
        if let minimizeButton {
            setIcon(minimizeButton, symbol: info.isMinimized ? "arrow.up.circle" : "minus.circle",
                    label: info.isMinimized ? "还原窗口" : "最小化窗口")
        }
    }

    /// Disable an unverified window. Never switch the command under a held mouse button.
    func updateMinimizeState(_ minimized: Bool?) {
        guard let button = minimizeButton, onCommand != nil, !button.trackingPress, !button.isHighlighted else { return }
        button.isEnabled = minimized != nil
        guard let minimized, minimized != info.isMinimized else { return }
        info = info.withMinimized(minimized)
        if minimized {
            thumb.image = placeholder
            hasThumbnail = false
            needsLayout = true
        }
        updateWindowState()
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
        let footer = hasCrossDisplayActions ? C.actionRow : 0
        let midY = bounds.midY + footer / 2
        // Reserve both trailing slots even before hover. Short grids can share the title row.
        let compact = !choosing && !isList && bounds.height - footer < C.tileFooter + C.buttonSide
        let trailing = choosing ? 0 : C.buttonSide + (minimizeButton == nil ? 0 : C.buttonSide + C.buttonGap)
        let narrow = hasCrossDisplayActions && bounds.width < CGFloat(PreviewSize.medium.rawValue)
        let icon = narrow ? C.buttonSide : C.iconSide
        let x = isList ? icon + 2 * (narrow ? C.buttonGap : inset) : inset + (compact ? C.buttonSide : 0)
        let y = isList ? midY - (C.titleHeight + C.captionHeight) / 2 : inset + footer
        let textWidth = max(0, bounds.width - x - inset - (isList || compact ? trailing : 0))
        title.frame = NSRect(x: x, y: y + C.captionHeight, width: textWidth, height: C.titleHeight)
        caption.frame = NSRect(x: x, y: y, width: textWidth, height: C.captionHeight)
        let area = NSRect(x: inset, y: C.tileFooter + footer, width: bounds.width - 2 * inset,
                          height: max(0, bounds.height - C.tileFooter - footer - inset))
        if isList {
            thumb.frame = NSRect(x: narrow ? C.buttonGap : inset, y: midY - icon / 2, width: icon, height: icon)
        } else if hasThumbnail {
            thumb.frame = area
        } else {
            let side = min(C.fallbackSide, area.height)
            thumb.frame = NSRect(x: area.midX - side / 2, y: area.midY - side / 2, width: side, height: side)
        }
        menuButton.frame = NSRect(x: bounds.maxX - C.buttonSide,
                                  y: isList ? midY - C.buttonSide / 2 : bounds.height - C.buttonSide,
                                  width: C.buttonSide, height: C.buttonSide)
        minimizeButton?.frame = menuButton.frame.offsetBy(dx: -C.buttonSide - C.buttonGap, dy: 0)
        closeButton.frame = NSRect(x: 0, y: bounds.height - C.buttonSide, width: C.buttonSide, height: C.buttonSide)
        layoutCrossDisplay(side: narrow ? C.buttonGap : inset)
    }

    private func layoutCrossDisplay(side: CGFloat) {
        guard let label = clickLabel, let button = alternateButton else { return }
        let labelWidth = ceil(label.intrinsicContentSize.width)
        let width = max(0, min(bounds.width - 2 * side - C.buttonGap - labelWidth,
                               button.intrinsicContentSize.width + C.actionPadding))
        button.frame = NSRect(x: bounds.maxX - side - width, y: C.buttonGap, width: width, height: C.buttonSide)
        let alignTitle = isList && title.frame.minX + labelWidth + C.buttonGap <= button.frame.minX
        label.frame = NSRect(x: alignTitle ? title.frame.minX : side, y: button.frame.midY - C.captionHeight / 2,
                             width: labelWidth, height: C.captionHeight)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateHover()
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

    override func mouseEntered(with event: NSEvent) {
        hovering = true
        if showsMinimizeButton { onMinimizeReveal?() }
    }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    private func overButtonSlot(_ point: NSPoint) -> Bool {
        minimizeButton?.frame.contains(point) == true || alternateButton?.frame.contains(point) == true
    }

    override func mouseDown(with event: NSEvent) {
        pressedInButtonSlot = overButtonSlot(convert(event.locationInWindow, from: nil))
        if !pressedInButtonSlot { updateHover(pressed: true) }
    }

    override func mouseUp(with event: NSEvent) {
        updateHover()
        let point = convert(event.locationInWindow, from: nil)
        // A disabled button or a drag across the reserved slot must not select the card.
        if !pressedInButtonSlot, !overButtonSlot(point), visibleRect.contains(point) {
            onSelect?(event.modifierFlags.contains(.option))
        }
    }

    override func accessibilityPerformPress() -> Bool {
        guard let onSelect else { return false }
        onSelect(false)
        return true
    }

    override func menu(for event: NSEvent) -> NSMenu? { choosing ? nil : windowMenu() }

    @objc private func showMenu() {
        windowMenu().popUp(positioning: nil, at: NSPoint(x: menuButton.frame.minX, y: menuButton.frame.minY), in: self)
    }

    @objc private func minimizeClicked() {
        guard showsMinimizeButton, minimizeButton?.isEnabled == true else { return }
        onCommand?(info.isMinimized ? .restore : .minimize)
    }

    @objc private func closeClicked() { onCommand?(.close) }

    // The button is the explicit equivalent of Option-click, independent of held modifiers.
    @objc private func selectAlternate() {
        guard alternateButton?.isHidden == false, alternateButton?.isEnabled == true else { return }
        onSelect?(true)
    }

    private func updateHover(pressed: Bool = false) {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            if keyboardEnabled {
                layer?.borderColor = NSColor.keyboardFocusIndicatorColor.withAlphaComponent(1).cgColor
                layer?.backgroundColor = isAccessibilitySelected()
                    ? NSColor.controlAccentColor.withAlphaComponent(WindowSearchLayout.highlightOpacity).cgColor : nil
                return
            }
            let color = NSColor.controlAccentColor.withAlphaComponent(pressed ? 0.24 : 0.13)
            layer?.backgroundColor = hovering || pressed ? color.cgColor : nil
            for button in [closeButton, minimizeButton, menuButton].compactMap({ $0 }) {
                button.layer?.backgroundColor = isList ? nil : NSColor.controlBackgroundColor.cgColor
            }
        }
        minimizeButton?.isHidden = placeholder == nil || (minimizeVisibility == .hover && !hovering)
        closeButton.isHidden = !hovering || isList
        menuButton.isHidden = !hovering && !isList
    }
}

/// A button that reacts to the first click even though its panel never becomes key.
final class FirstMouseButton: NSButton {
    private(set) var trackingPress = false

    override func mouseDown(with event: NSEvent) {
        trackingPress = true
        defer { trackingPress = false }
        super.mouseDown(with: event)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
