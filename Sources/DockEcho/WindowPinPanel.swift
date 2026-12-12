import AppKit
import Carbon.HIToolbox

/// Never put a window title or alias in an NSMenu or the system's window history.
final class WindowPinPanel: NSPanel, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {
    private typealias L = WindowPinLayout
    private typealias C = WindowSearchLayout
    private let heading = NSTextField(labelWithString: WindowPinDefaults.title)
    private let count = NSTextField(labelWithString: "")
    let status = NSTextField(labelWithString: "")
    let table = NSTableView()
    let alias = NSTextField()
    let primary = NSButton()
    let secondary = NSButton()
    private(set) var rows = [WindowPinRow]()
    private(set) var editing: WindowPinRow?
    var onDismiss: (() -> Void)?
    var onOpen: ((WindowPinRow) -> Void)?
    var onEdit: ((WindowPinRow) -> Void)?
    var onRemove: ((WindowPinRow) -> Void)?
    var onSave: ((WindowPinRow, String) -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    static func placement(in visible: NSRect, count: Int, editing: Bool) -> NSRect? {
        let area = visible.insetBy(dx: C.inset, dy: C.inset)
        let width = min(L.width, area.width)
        let rows = max(L.minimumRows, min(L.visibleRows, count))
        let height = min(area.height, editing ? L.editorHeight : L.header + L.footer + C.row * CGFloat(rows))
        guard width >= L.minimumWidth, height >= L.editorHeight else { return nil }
        return NSRect(x: floor(area.midX - width / 2), y: floor(area.midY - height / 2), width: width, height: height)
    }

    init(frame: NSRect) {
        super.init(contentRect: frame, styleMask: [.titled, .nonactivatingPanel, .fullSizeContentView],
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
        let symbol = NSImageView(image: NSImage(systemSymbolName: WindowPinDefaults.symbol, accessibilityDescription: nil)!)
        symbol.contentTintColor = .controlAccentColor
        heading.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        for field in [count, status] {
            field.font = .preferredFont(forTextStyle: .callout)
            field.textColor = .secondaryLabelColor
        }
        let header = NSStackView(views: [symbol, heading, NSView(), count])
        attach(header, margin: C.horizontalInset)
        header.topAnchor.constraint(equalTo: surface.topAnchor).isActive = true
        header.heightAnchor.constraint(equalToConstant: L.header).isActive = true
        for button in [primary, secondary] {
            button.bezelStyle = .rounded
            button.target = self
        }
        primary.action = #selector(confirm)
        secondary.action = #selector(alternative)
        message("正在确认窗口…")
    }

    private func attach(_ view: NSView, margin: CGFloat) {
        guard let surface = contentView else { return }
        surface.addSubview(view)
        view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: margin),
            view.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -margin)
        ])
    }

    func message(_ text: String) {
        status.removeFromSuperview()
        status.stringValue = text
        status.alignment = .center
        attach(status, margin: C.horizontalInset)
        status.centerYAnchor.constraint(equalTo: contentView!.centerYAnchor).isActive = true
    }

    private func footer(_ hint: String) {
        status.removeFromSuperview()
        status.stringValue = hint
        status.alignment = .left
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let bar = NSStackView(views: [status, NSView(), secondary, primary])
        bar.spacing = C.inset
        attach(bar, margin: C.horizontalInset)
        bar.bottomAnchor.constraint(equalTo: contentView!.bottomAnchor).isActive = true
        bar.heightAnchor.constraint(equalToConstant: L.footer).isActive = true
    }

    func list(_ items: [WindowPinRow], total: Int, hint: String? = nil) {
        rows = items
        count.stringValue = "\(total) / \(WindowPinDefaults.capacity)"
        guard !items.isEmpty else { return message(hint ?? "在窗口预览中右键，选择「固定窗口…」") }
        primary.title = "改别名"
        secondary.title = "取消固定"
        primary.toolTip = "修改临时别名（⌘E）"
        secondary.toolTip = "取消固定（⌘⌫）"
        footer(hint ?? "↑↓ 选择   ↩ 打开")
        table.style = .plain
        table.headerView = nil
        table.backgroundColor = .clear
        table.intercellSpacing = .zero
        table.focusRingType = .none
        table.rowHeight = C.row
        table.addTableColumn(NSTableColumn(identifier: .init("pin")))
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(click)
        table.allowsEmptySelection = false
        table.setAccessibilityLabel("在原屏打开固定窗口")
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = table
        attach(scroll, margin: C.inset)
        scroll.topAnchor.constraint(equalTo: contentView!.topAnchor, constant: L.header).isActive = true
        scroll.bottomAnchor.constraint(equalTo: contentView!.bottomAnchor, constant: -L.footer).isActive = true
        table.reloadData()
        table.selectRowIndexes([0], byExtendingSelection: false)
        makeFirstResponder(table)
    }

    func edit(_ row: WindowPinRow, existing: Bool, total: Int) {
        editing = row
        count.stringValue = "\(total) / \(WindowPinDefaults.capacity)"
        heading.stringValue = existing ? "修改临时别名" : WindowPinDefaults.title
        primary.title = existing ? "保存" : "固定"
        secondary.title = "取消"
        footer("回车确认   esc 取消")
        alias.usesSingleLineMode = true
        alias.cell?.isScrollable = true
        alias.placeholderString = "临时别名（选填）"
        alias.setAccessibilityLabel("临时别名")
        alias.stringValue = row.pin.alias
        alias.delegate = self
        alias.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let hint = NSTextField(labelWithString: "留空跟随窗口标题，最多 \(WindowPinDefaults.aliasLimit) 字。")
        hint.textColor = .secondaryLabelColor
        hint.font = .preferredFont(forTextStyle: .callout)
        let fields = NSStackView(views: [alias, hint])
        fields.orientation = .vertical
        fields.alignment = .leading
        fields.spacing = C.inset
        attach(fields, margin: C.horizontalInset)
        fields.centerYAnchor.constraint(equalTo: contentView!.centerYAnchor).isActive = true
        alias.widthAnchor.constraint(equalTo: fields.widthAnchor).isActive = true
        makeFirstResponder(alias)
    }

    func controlTextDidChange(_ obj: Notification) {
        primary.isEnabled = WindowPin.normalized(alias.stringValue) != nil
        status.stringValue = primary.isEnabled ? "回车确认   esc 取消" : "别名过长"
        status.textColor = primary.isEnabled ? .secondaryLabelColor : .systemRed
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        guard !textView.hasMarkedText() else { return false }
        switch command {
        case #selector(insertNewline(_:)): confirm()
        case #selector(cancelOperation(_:)): onDismiss?()
        default: return false
        }
        return true
    }

    private var selected: WindowPinRow? { rows.indices.contains(table.selectedRow) ? rows[table.selectedRow] : nil }

    // Only intercept list commands. Never take Return, arrows or Escape from an input method.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, firstResponder === table, let selected {
            switch Int(event.keyCode) {
            case kVK_Return, kVK_ANSI_KeypadEnter: onOpen?(selected); return
            case kVK_Escape: onDismiss?(); return
            case kVK_ANSI_E where event.modifierFlags.contains(.command): confirm(); return
            case kVK_Delete where event.modifierFlags.contains(.command): alternative(); return
            default: break
            }
        }
        super.sendEvent(event)
    }

    @objc private func click() {
        guard rows.indices.contains(table.clickedRow) else { return }
        onOpen?(rows[table.clickedRow])
    }

    @objc private func confirm() {
        if let editing {
            guard primary.isEnabled, (alias.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
            onSave?(editing, alias.stringValue)
        } else if let selected { onEdit?(selected) }
    }

    @objc private func alternative() {
        if editing != nil { onDismiss?() }
        else if let selected { onRemove?(selected) }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { WindowResultHighlight() }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        rows[row].result.cell()
    }

    override func resignKey() {
        super.resignKey()
        onDismiss?()
    }

    override func cancelOperation(_ sender: Any?) { onDismiss?() }

    func clear() {
        onDismiss = nil
        onOpen = nil
        onEdit = nil
        onRemove = nil
        onSave = nil
        orderOut(nil)
        alias.delegate = nil
        alias.currentEditor()?.string = ""
        alias.abortEditing()
        alias.stringValue = ""
        undoManager?.removeAllActions()
        editing = nil
        rows.removeAll()
        table.reloadData()
    }
}
