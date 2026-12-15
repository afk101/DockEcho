import AppKit

/// Floating panel holding the window thumbnails of one app.
final class PreviewPanel: DockPopoverPanel {
    let content = PreviewContentView()
    private var cancelChoice: (() -> Void)?
    private weak var previousKey: NSWindow?

    // A nonactivating panel borrows the keyboard only for an explicit click.
    override var canBecomeKey: Bool { cancelChoice != nil }

    func showChoice(cancel: @escaping () -> Void) {
        previousKey = NSApp.keyWindow
        cancelChoice = cancel
        makeKeyAndOrderFront(nil)
    }

    func dismiss() {
        // AppKit returns focus to other apps. An accessory may have had its own key window.
        let restore = isKeyWindow ? previousKey : nil
        previousKey = nil
        cancelChoice = nil
        orderOut(nil)
        if NSApp.isActive, NSApp.keyWindow == nil, let restore, restore.isVisible { restore.makeKey() }
    }

    override func cancelOperation(_ sender: Any?) { cancelChoice?() }

    override func resignKey() {
        super.resignKey()
        cancelChoice?()
    }

    init() {
        super.init(content: content)
    }
}

private final class PreviewDocument: NSView {
    override var isFlipped: Bool { true }
}

final class PreviewContentView: NSVisualEffectView, NSMenuDelegate {
    private typealias C = PreviewPanelConstants
    private let header = NSTextField(labelWithString: "")
    private let counter = NSTextField(labelWithString: "")
    private var keyboardHint: NSTextField?
    private let scroll = NSScrollView()
    private let document = PreviewDocument()
    private var groups = [[PreviewTileView]]()
    private var available = NSSize.zero
    private var size = PreviewDefaults.defaultSize
    private(set) var isList = false

    var onSelect: ((WindowInfo, Bool) -> Void)?
    var onCommand: ((WindowInfo, PreviewCommand) -> Void)?
    var onMinimizeReveal: (() -> Void)?
    var visibleMinimizeTiles: [PreviewTileView] {
        groups.joined().filter { $0.showsMinimizeButton && !$0.visibleRect.isEmpty }
    }
    private weak var activeMenu: NSMenu?
    var afterMenu: (() -> Void)?
    var isTrackingMenu: Bool { activeMenu != nil }
    var isEmpty: Bool { groups.isEmpty }
    var windows: [WindowInfo] { groups.joined().map(\.info) }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        material = .popover
        blendingMode = .behindWindow
        state = .active
        applyDockPopoverCorners()
        layer?.cornerCurve = .continuous

        header.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        header.lineBreakMode = .byTruncatingTail
        counter.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        counter.textColor = .labelColor
        counter.alphaValue = C.captionOpacity
        addSubview(header)
        addSubview(counter)

        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = false
        scroll.documentView = document
        addSubview(scroll)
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

    func menuWillOpen(_ menu: NSMenu) { activeMenu = menu }
    func menuDidClose(_ menu: NSMenu) {
        activeMenu = nil
        let resume = afterMenu
        afterMenu = nil
        resume?()
    }

    func clear() {
        afterMenu = nil
        activeMenu?.discardPrivateItems()
        groups.joined().forEach { $0.retire() }
        activeMenu = nil
        header.stringValue = ""
        header.toolTip = nil
        counter.stringValue = ""
        keyboardHint?.removeFromSuperview()
        keyboardHint = nil
        document.subviews = []
        groups.removeAll()
    }

    /// Replaces the tiles; returns the size the panel needs.
    func show(appName: String, groups: [PreviewGroup], placeholder: NSImage, available: NSSize,
              mode: PreviewMode, size: PreviewSize, pinMenu: PreviewPinMenu? = nil,
              preparePair: WindowPairController.Prepare? = nil,
              tileUndoTicket: ((WindowInfo) -> UInt?)? = nil,
              minimizeVisibility: PreviewMinimizeVisibility? = nil, choosing: Bool = false,
              crossDisplayOriginalFirst: (WindowInfo) -> Bool? = { _ in nil }) -> NSSize {
        clear()
        self.available = available
        self.size = size
        header.stringValue = choosing ? MouseShortcutConstants.chooseHeader + C.captionSeparator + appName : appName
        header.toolTip = appName
        let actions = groups.flatMap(\.windows).map { choosing ? nil : crossDisplayOriginalFirst($0) }
        let slots = IndexSet(actions.indices.filter { actions[$0] != nil })
        let layout = WindowPreviewLayout(counts: groups.map { $0.windows.count }, available: available,
                                         mode: mode, size: size, actions: slots)
        isList = layout.isList
        var index = 0
        self.groups = groups.map { group in
            group.windows.map { info in
                let tile = PreviewTileView(info: info, display: group.label, placeholder: placeholder,
                                           isList: isList, minimizeVisibility: minimizeVisibility, choosing: choosing,
                                           crossDisplayOriginalFirst: actions[index])
                index += 1
                tile.onMinimizeReveal = onMinimizeReveal
                tile.onSelect = { [weak self, weak tile] option in
                    guard let self, let tile, tile.superview === self.document else { return }
                    self.onSelect?(tile.info, option)
                }
                document.addSubview(tile)
                guard !choosing else { return tile }
                tile.menuDelegate = self
                tile.pinMenu = pinMenu
                tile.preparePair = preparePair
                tile.tileUndoTicket = tileUndoTicket
                tile.onCommand = { [weak self, weak tile] command in
                    if let tile { self?.onCommand?(tile.info, command) }
                }
                return tile
            }
        }
        apply(layout)
        document.scroll(.zero)
        return layout.panelSize
    }

    /// The keyboard borrows the title-list layout, not the mouse panel or any capture work.
    func showKeyboardList(appName: String, groups: [PreviewGroup], placeholder: NSImage, available: NSSize) -> NSSize {
        let footer = available.height >= 2 * C.header + C.listHeight ? C.header - C.padding : 0
        var size = show(appName: appName, groups: groups, placeholder: placeholder,
                        available: NSSize(width: available.width, height: available.height - footer),
                        mode: .list, size: PreviewDefaults.defaultSize, choosing: true)
        let rows = self.groups.joined()
        let count = rows.count
        for (index, tile) in rows.enumerated() { tile.enableKeyboard(number: index + 1, total: count) }
        guard footer > 0 else { return size }
        for view in [header, counter, scroll] { view.frame.origin.y += footer }
        size.height += footer
        let hint = NSTextField(labelWithString: CopyFocusStyle.listHint)
        hint.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        hint.textColor = .labelColor
        hint.alphaValue = C.captionOpacity
        hint.alignment = .center
        hint.frame = NSRect(x: C.padding, y: C.padding, width: size.width - 2 * C.padding, height: C.captionHeight)
        if hint.intrinsicContentSize.width > hint.frame.width { hint.stringValue = CopyFocusStyle.compactHint }
        hint.setAccessibilityElement(false)
        addSubview(hint)
        keyboardHint = hint
        return size
    }

    /// The first responder is the selection. Scroll the whole row into view even on short screens.
    func focusKeyboardRow(offset: Int, contrast: Bool) -> Bool {
        guard let window else { return false }
        let rows = groups.flatMap { $0 }
        let previous = window.firstResponder as? PreviewTileView
        let index = previous.flatMap { rows.firstIndex(of: $0) }
        guard !rows.isEmpty, offset == 0 || index != nil else { return false }
        let next = rows[min(max(0, (index ?? 0) + offset), rows.count - 1)]
        guard next.acceptsFirstResponder, window.makeFirstResponder(next) else { return false }
        previous?.setKeyboardSelection(false, contrast: contrast)
        next.setKeyboardSelection(true, contrast: contrast)
        next.scrollToVisible(next.bounds)
        NSAccessibility.post(element: next, notification: .focusedUIElementChanged)
        return true
    }

    /// Removes the tile of a closed window; returns the new size.
    /// Keep the current mode and remaining thumbnails.
    func remove(_ info: WindowInfo) -> NSSize {
        groups = groups.compactMap { group in
            let kept = group.filter { tile in
                guard tile.info.isSame(as: info) else { return true }
                tile.retire()
                tile.removeFromSuperview()
                return false
            }
            return kept.isEmpty ? nil : kept
        }
        guard !isEmpty else { return .zero }
        let actions = groups.joined().enumerated().compactMap { $1.hasCrossDisplayActions ? $0 : nil }
        let layout = WindowPreviewLayout(counts: groups.map(\.count), available: available,
                                         mode: isList ? .list : .thumbnails, size: size, actions: IndexSet(actions))
        apply(layout)
        return layout.panelSize
    }

    func setThumbnail(_ image: CGImage, for id: CGWindowID) {
        guard id != 0 else { return }
        groups.joined().first { $0.info.windowID == id }?.setThumbnail(image)
    }

    private func apply(_ layout: WindowPreviewLayout) {
        let size = layout.panelSize
        counter.stringValue = "\(layout.tiles.count) 个窗口"
        counter.sizeToFit()
        let midY = size.height - C.header / 2
        counter.frame.origin = NSPoint(x: size.width - C.padding - counter.frame.width,
                                       y: floor(midY - counter.frame.height / 2))
        header.frame = NSRect(x: C.padding, y: midY - C.titleHeight / 2,
                              width: counter.frame.minX - 2 * C.padding, height: C.titleHeight)
        scroll.frame = layout.scrollFrame
        scroll.hasVerticalScroller = layout.documentSize.height > scroll.frame.height
        scroll.verticalScroller?.controlSize = .small
        document.setFrameSize(layout.documentSize)
        for (tile, frame) in zip(groups.joined(), layout.tiles) { tile.frame = frame }
        document.subviews.compactMap { $0 as? NSBox }.forEach { $0.removeFromSuperview() }
        for y in layout.separators {
            let line = NSBox()
            line.boxType = .custom
            line.borderWidth = 0
            line.fillColor = .separatorColor
            line.frame = NSRect(x: 0, y: y, width: layout.documentSize.width, height: 1)
            document.addSubview(line)
        }
    }
}
