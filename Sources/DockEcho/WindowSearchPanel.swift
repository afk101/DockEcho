import AppKit

/// The text editor owns keyboard focus. A nonactivating panel borrows it without
/// activating DockEcho or having to guess which previous window to raise on Escape.
final class WindowSearchPanel: NSPanel, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private typealias C = WindowSearchLayout
    let query = NSTextField()
    let table = NSTableView()
    private let status = NSTextField(labelWithString: "")
    private let empty = NSTextField(labelWithString: "")
    private(set) var all: [WindowSearchResult] = []
    private var filtered: [WindowSearchResult] = []
    private(set) var loading = true
    private(set) var revision = 0
    var onChoose: ((WindowSearchResult) -> Void)?
    var onDismiss: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    static func placement(in visible: NSRect) -> NSRect? {
        let area = visible.insetBy(dx: C.inset, dy: C.inset)
        let width = min(area.width, C.width)
        let height = min(area.height, C.header + C.footer + C.row * C.rows + C.inset * 2)
        guard width >= C.minimum.width, height >= C.minimum.height else { return nil }
        return NSRect(x: floor(area.midX - width / 2), y: floor(area.midY - height / 2), width: width, height: height)
    }

    init(frame: NSRect, frontOnly: Bool) {
        super.init(contentRect: frame, styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isMovable = false
        isRestorable = false
        isReleasedWhenClosed = false
        isExcludedFromWindowsMenu = true
        animationBehavior = .none
        level = .floating
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        hidesOnDeactivate = false
        setFrame(frame, display: false)
        let surface = NSVisualEffectView(frame: NSRect(origin: .zero, size: frame.size))
        surface.material = .popover
        surface.state = .active
        surface.blendingMode = .behindWindow
        contentView = surface
        configureHeader(surface, frontOnly)
        configureResults(surface)
        configureFooter(surface)
        initialFirstResponder = query
        updateStatus()
    }

    private func configureHeader(_ surface: NSView, _ frontOnly: Bool) {
        let scope = NSTextField(labelWithString: frontOnly ? "仅前台应用" : "全部应用")
        scope.font = .preferredFont(forTextStyle: .callout)
        scope.textColor = .secondaryLabelColor
        scope.setContentCompressionResistancePriority(.required, for: .horizontal)
        let icon = NSImageView(image: NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)!)
        icon.symbolConfiguration = .init(pointSize: C.headingSize, weight: .medium)
        icon.contentTintColor = .controlAccentColor
        query.isBezeled = false
        query.drawsBackground = false
        query.usesSingleLineMode = true
        query.cell?.isScrollable = true
        query.focusRingType = .none
        query.placeholderString = "应用名或窗口标题"
        query.font = .systemFont(ofSize: C.headingSize)
        query.setAccessibilityLabel("搜索窗口")
        query.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        query.delegate = self
        let header = NSStackView(views: [icon, query, scope])
        header.spacing = C.inset
        pinBar(header, to: surface, height: C.header, top: true)
    }

    private func configureFooter(_ surface: NSView) {
        let help = NSTextField(labelWithString: "↑↓ 选择    ↩ 打开    esc 取消")
        for label in [help, status] {
            label.font = .preferredFont(forTextStyle: .callout)
            label.textColor = .secondaryLabelColor
        }
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let footer = NSStackView(views: [status, NSView(), help])
        pinBar(footer, to: surface, height: C.footer, top: false)
    }

    private func pinBar(_ bar: NSStackView, to surface: NSView, height: CGFloat, top: Bool) {
        let separator = NSBox()
        separator.boxType = .separator
        for view in [bar, separator] {
            surface.addSubview(view)
            view.translatesAutoresizingMaskIntoConstraints = false
        }
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: C.horizontalInset),
            bar.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -C.horizontalInset),
            bar.heightAnchor.constraint(equalToConstant: height),
            top ? bar.topAnchor.constraint(equalTo: surface.topAnchor) : bar.bottomAnchor.constraint(equalTo: surface.bottomAnchor),
            separator.leadingAnchor.constraint(equalTo: surface.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: surface.trailingAnchor),
            separator.centerYAnchor.constraint(equalTo: top ? bar.bottomAnchor : bar.topAnchor)
        ])
    }

    private func configureResults(_ surface: NSView) {
        table.style = .plain
        table.headerView = nil
        table.backgroundColor = .clear
        table.intercellSpacing = .zero
        table.rowHeight = C.row
        table.focusRingType = .none
        table.addTableColumn(NSTableColumn(identifier: .init("window")))
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clickRow)
        table.setAccessibilityLabel("当前桌面的窗口")
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = table
        empty.textColor = .secondaryLabelColor
        for view in [scroll, empty] {
            surface.addSubview(view)
            view.translatesAutoresizingMaskIntoConstraints = false
        }
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: surface.topAnchor, constant: C.header + C.inset),
            scroll.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: C.inset),
            scroll.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -C.inset),
            scroll.bottomAnchor.constraint(equalTo: surface.bottomAnchor, constant: -C.footer - C.inset),
            empty.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            empty.centerYAnchor.constraint(equalTo: scroll.centerYAnchor)
        ])
    }

    func append(_ results: [WindowSearchResult], finished: Bool) {
        loading = !finished
        all.append(contentsOf: results)
        let terms = query.stringValue.split(whereSeparator: \.isWhitespace)
        // Late applications append; they cannot change the window under the selection.
        filtered.append(contentsOf: results.filter { $0.matches(terms) })
        table.noteNumberOfRowsChanged()
        if table.selectedRow == -1 { select(0) }
        updateStatus()
    }

    private func updateStatus() {
        status.stringValue = "\(filtered.count) 个窗口" + (loading ? " · 查找中" : "")
        empty.isHidden = !filtered.isEmpty
        empty.stringValue = loading ? "正在查找窗口…" : (all.isEmpty ? "当前桌面没有可搜索的窗口" : "没有匹配的窗口")
    }

    func clear() {
        revision &+= 1
        onDismiss = nil
        onChoose = nil
        query.delegate = nil
        query.currentEditor()?.string = ""
        query.abortEditing()
        query.stringValue = ""
        all.removeAll()
        filtered.removeAll()
        table.reloadData()
        orderOut(nil)
    }

    override func resignKey() {
        super.resignKey()
        onDismiss?()
    }

    override func cancelOperation(_ sender: Any?) { onDismiss?() }

    func controlTextDidChange(_ obj: Notification) {
        revision &+= 1
        let terms = query.stringValue.split(whereSeparator: \.isWhitespace)
        filtered = all.filter { $0.matches(terms) }
        table.reloadData()
        select(0)
        updateStatus()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        guard !textView.hasMarkedText() else { return false }
        switch command {
        case #selector(moveUp(_:)): select(table.selectedRow - 1)
        case #selector(moveDown(_:)): select(table.selectedRow + 1)
        case #selector(insertNewline(_:)): choose()
        case #selector(cancelOperation(_:)): onDismiss?()
        default: return false
        }
        return true
    }

    private func select(_ index: Int) {
        guard filtered.indices.contains(index) else { return }
        revision &+= 1
        table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        table.scrollRowToVisible(index)
    }

    @objc private func clickRow() {
        guard filtered.indices.contains(table.clickedRow) else { return }
        select(table.clickedRow)
        choose()
    }

    private func choose() {
        guard filtered.indices.contains(table.selectedRow) else { return }
        revision &+= 1
        onChoose?(filtered[table.selectedRow])
    }

    func numberOfRows(in tableView: NSTableView) -> Int { filtered.count }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { WindowResultHighlight() }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        filtered[row].cell()
    }
}

extension WindowSearchResult {
    /// Search and pins show the same origin and restoration state.
    @MainActor func cell() -> NSTableCellView {
        typealias C = WindowSearchLayout
        let cell = NSTableCellView()
        let name = window.title.isEmpty ? "无标题窗口" : window.title
        let title = NSTextField(labelWithString: name)
        title.font = SettingsWindowFont.label
        let detail = NSTextField(labelWithString: "\(app.name)  ·  \(screenLabel)")
        detail.font = .preferredFont(forTextStyle: .callout)
        detail.textColor = .labelColor
        for label in [title, detail] {
            label.lineBreakMode = .byTruncatingMiddle
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        let image = app.process?.icon ?? NSImage(systemSymbolName: "macwindow", accessibilityDescription: nil)!
        let icon = NSImageView(image: image)
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.contentTintColor = .controlAccentColor
        let labels = NSStackView(views: [title, detail])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = C.labelGap
        let content = NSStackView(views: [icon, labels])
        content.spacing = C.inset
        if window.isMinimized {
            let minimized = NSTextField(labelWithString: "已最小化")
            minimized.font = .preferredFont(forTextStyle: .callout)
            minimized.setContentCompressionResistancePriority(.required, for: .horizontal)
            content.addArrangedSubview(minimized)
        }
        cell.textField = title
        cell.imageView = icon
        cell.addSubview(content)
        content.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: C.inset),
            content.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -C.inset),
            content.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: C.icon),
            icon.heightAnchor.constraint(equalToConstant: C.icon)
        ])
        return cell
    }
}

final class WindowResultHighlight: NSTableRowView {
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }

    override func drawSelection(in dirtyRect: NSRect) {
        let radius = WindowSearchLayout.cornerRadius
        let region = NSRect(x: 0, y: 0, width: visibleRect.width, height: bounds.height)
        let shape = NSBezierPath(roundedRect: region.insetBy(dx: 1, dy: 1), xRadius: radius, yRadius: radius)
        NSColor.controlAccentColor.withAlphaComponent(WindowSearchLayout.highlightOpacity).setFill()
        shape.fill()
        NSColor.keyboardFocusIndicatorColor.setStroke()
        shape.stroke()
    }
}
