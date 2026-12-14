import AppKit

/// Floating panel holding the window thumbnails of one app.
final class PreviewPanel: DockPopoverPanel {
    let content = PreviewContentView()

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
        document.subviews = []
        groups.removeAll()
    }

    /// Replaces the tiles; returns the size the panel needs.
    func show(appName: String, groups: [PreviewGroup], placeholder: NSImage, available: NSSize,
              mode: PreviewMode, size: PreviewSize, pinMenu: PreviewPinMenu? = nil,
              preparePair: WindowPairController.Prepare? = nil,
              minimizeVisibility: PreviewMinimizeVisibility? = nil) -> NSSize {
        clear()
        self.available = available
        self.size = size
        header.stringValue = appName
        header.toolTip = appName
        let layout = WindowPreviewLayout(counts: groups.map { $0.windows.count }, available: available,
                                         mode: mode, size: size)
        isList = layout.isList
        self.groups = groups.map { group in
            group.windows.map { info in
                let tile = PreviewTileView(info: info, display: group.label, placeholder: placeholder,
                                           isList: isList, minimizeVisibility: minimizeVisibility)
                tile.onMinimizeReveal = onMinimizeReveal
                tile.onSelect = { [weak self, weak tile] option in
                    if let tile { self?.onSelect?(tile.info, option) }
                }
                tile.menuDelegate = self
                tile.pinMenu = pinMenu
                tile.preparePair = preparePair
                tile.onCommand = { [weak self, weak tile] command in
                    if let tile { self?.onCommand?(tile.info, command) }
                }
                document.addSubview(tile)
                return tile
            }
        }
        apply(layout)
        document.scroll(.zero)
        return layout.panelSize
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
        let layout = WindowPreviewLayout(counts: groups.map(\.count), available: available,
                                         mode: isList ? .list : .thumbnails, size: size)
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
