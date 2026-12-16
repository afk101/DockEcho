import AppKit
import Carbon.HIToolbox

/// Dock copies and the independent command present the same nonactivating panel.
class FileTray: NSPanel {
    static let sharedStore = FileTrayStore()
    static let shared = FileTray(store: sharedStore, defaults: .standard)
    let tray: FileTrayView
    private let reader: TrayPreviewReader
    private var preview: TrayPreviewView? { contentView as? TrayPreviewView }
    private let publish: TrayCopyJob.Publish
    private var review: TrayCopyView?
    private var batch: TrayCopyBatch?

    init(store: FileTrayStore, defaults: UserDefaults, reader: TrayPreviewReader = TrayPreviewReader(),
         publish: @escaping TrayCopyJob.Publish = TrayCopyJob.publish) {
        self.reader = reader
        self.publish = publish
        tray = FileTrayView(store: store, defaults: defaults)
        super.init(contentRect: NSRect(origin: .zero, size: FileTrayConstants.initialSize),
                   styleMask: [.titled, .closable, .resizable, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        title = FileTrayConstants.title
        contentView = tray
        contentMinSize = FileTrayConstants.minimumSize
        isReleasedWhenClosed = false
        isRestorable = false
        isFloatingPanel = true
        hidesOnDeactivate = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        initialFirstResponder = tray.table
        autorecalculatesKeyViewLoop = true
        tray.copyButton.target = self
        tray.copyButton.action = #selector(reviewCopy)
        NotificationCenter.default.addObserver(self, selector: #selector(selectionChanged),
                                               name: FileTrayConstants.itemsChanged, object: store)
        NotificationCenter.default.addObserver(self, selector: #selector(endReview),
                                               name: NSWindow.willCloseNotification, object: self)
        NotificationCenter.default.addObserver(self, selector: #selector(endPreview),
                                               name: NSWindow.willCloseNotification, object: self)
        NotificationCenter.default.addObserver(self, selector: #selector(checkEnabled),
                                               name: UserDefaults.didChangeNotification, object: defaults)
    }

    @objc private func checkEnabled() {
        if let preview, !preview.allowed { endPreview() }
        if !tray.defaults.canCopyFromTray || review?.catalogChanged == true { endReview() }
        tray.updateSelection()
        if tray.defaults.presentationProtected {
            hide()
            tray.isHidden = true
            tray.refresh()
        } else if isVisible && !tray.defaults.fileTrayEnabled { hide() }
    }

    func show(on target: NSScreen?) {
        guard tray.defaults.fileTrayAvailable else { hide(); return }
        endPreview()
        tray.isHidden = false
        if let target = target ?? NSScreen.main, !isVisible || screen != target {
            let area = target.visibleFrame
            var next = frame
            next.size.width = min(area.width, next.width)
            next.size.height = min(area.height, next.height)
            next.origin = NSPoint(x: area.midX - next.width / 2, y: area.midY - next.height / 2)
            setFrame(next.integral, display: false)
        }
        tray.refresh()
        makeKeyAndOrderFront(nil)
        makeFirstResponder(review?.table ?? tray.table)
    }

    fileprivate func previewSelection() {
        guard contentView === tray, !tray.isHidden, tray.defaults.canPreviewFromTray,
              let page = TrayPreviewView(tray: tray, reader: reader) else { return }
        page.back = { [weak self] in self?.endPreview() }
        contentView = page
        guard makeFirstResponder(page) else { endPreview(); return }
        page.showItem()
    }

    @objc private func endPreview() {
        guard let page = preview else { return }
        page.retire()
        contentView = tray
        guard tray.defaults.fileTrayAvailable else { return }
        makeFirstResponder(tray.table)
        tray.layoutSubtreeIfNeeded()
        tray.table.scroll(page.origin)
    }

    @objc private func reviewCopy() {
        let rows = tray.table.selectedRowIndexes
        guard contentView === tray, !tray.isHidden, tray.defaults.canCopyFromTray,
              batch?.running != true, let last = rows.last, last < tray.store.items.count else { return }
        let work = TrayCopyBatch(defaults: tray.defaults, publish: publish)
        let page = TrayCopyView(sources: rows.map { tray.store.items[$0] }, defaults: tray.defaults, batch: work)
        page.back = { [weak self] in self?.endReview() }
        work.didFinish = { [weak self] in
            guard let self else { return }
            self.tray.waitingForCopy = false
            if self.review == nil { self.batch = nil }
        }
        batch = work
        review = page
        title = TrayCopyDefaults.title
        contentView = page
        makeFirstResponder(page.table)
    }

    @objc private func selectionChanged() {
        endPreview()
        if batch?.jobs.isEmpty == true { endReview() }
    }

    @objc private func endReview() {
        guard let page = review else { return }
        page.retire()
        review = nil
        title = FileTrayConstants.title
        contentView = tray
        // After dismissal a previously submitted OS call may still be completing.
        tray.waitingForCopy = batch?.running == true
        if !tray.waitingForCopy { batch = nil }
        if tray.defaults.fileTrayAvailable { makeFirstResponder(tray.table) }
    }

    func hide() {
        orderOut(nil)
        endReview()
    }

    override func orderOut(_ sender: Any?) {
        endPreview()
        super.orderOut(sender)
    }

    override func cancelOperation(_ sender: Any?) {
        if preview != nil { endPreview(); return }
        if let review { review.cancelOrBack() } else { hide() }
    }

    override func becomeKey() {
        super.becomeKey()
        if preview == nil { tray.refresh() }
    }
}

final class FileTrayTable: NSTableView {
    var canExport: ((IndexSet) -> Bool)?
    var pasteboard: () -> NSPasteboard = { .general }

    override func keyDown(with event: NSEvent) {
        guard event.keyCode == kVK_Space,
              event.modifierFlags.intersection([.command, .option, .control, .shift, .function]).isEmpty,
              let panel = window as? FileTray, event.window === panel, panel.isKeyWindow,
              panel.firstResponder === self, panel.tray.defaults.canPreviewFromTray
        else { super.keyDown(with: event); return }
        if !event.isARepeat { panel.previewSelection() }
    }

    // Reject a mixed valid/stale selection as a unit before AppKit asks for individual writers.
    override func canDragRows(with rowIndexes: IndexSet, at mouseDownPoint: NSPoint) -> Bool {
        canExport?(rowIndexes) == true
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if performClipboardKeyEquivalent(with: event) { return true }
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           event.charactersIgnoringModifiers == "a" {
            selectAll(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

final class FileTrayView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    private typealias C = FileTrayConstants
    let store: FileTrayStore
    let defaults: UserDefaults
    let table = FileTrayTable()
    let removeButton = NSButton(title: "移除所选", target: nil, action: #selector(removeSelection))
    let copyButton = NSButton(title: TrayCopyDefaults.action, target: nil, action: nil)
    var waitingForCopy = false { didSet { updateSelection() } }
    let clearButton = NSButton(title: "清空", target: nil, action: #selector(clearAll))
    private let note = NSTextField(labelWithString: "")
    private let count = NSTextField(labelWithString: "")
    private let scroll = NSScrollView()
    private let empty = NSStackView()

    init(store: FileTrayStore, defaults: UserDefaults) {
        self.store = store
        self.defaults = defaults
        super.init(frame: NSRect(origin: .zero, size: C.initialSize))
        registerForDraggedTypes([.fileURL])
        configureList()
        configureLayout()
        NotificationCenter.default.addObserver(self, selector: #selector(contentsChanged),
                                               name: C.itemsChanged, object: store)
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func configureList() {
        table.headerView = nil
        table.style = .inset
        table.backgroundColor = .controlBackgroundColor
        table.rowHeight = C.rowHeight
        table.allowsMultipleSelection = true
        table.setAccessibilityLabel(C.title)
        table.addTableColumn(NSTableColumn(identifier: C.columnID))
        table.dataSource = self
        table.delegate = self
        table.setDraggingSourceOperationMask(C.exportOperation, forLocal: true)
        table.setDraggingSourceOperationMask(C.exportOperation, forLocal: false)
        table.canExport = { [weak self] rows in
            guard let self, self.available else { return false }
            guard self.store.dragURLs(at: rows) != nil else { self.refresh(); return false }
            return true
        }
        scroll.hasVerticalScroller = true
        scroll.backgroundColor = .controlBackgroundColor
        scroll.autohidesScrollers = true
        scroll.documentView = table
        scroll.wantsLayer = true
        scroll.layer?.cornerRadius = C.radius
        scroll.layer?.cornerCurve = .continuous
        scroll.layer?.masksToBounds = true
    }

    private func configureLayout() {
        count.font = SettingsWindowFont.label
        count.setContentHuggingPriority(.defaultLow, for: .horizontal)
        removeButton.target = self
        removeButton.keyEquivalent = "\u{7f}"
        removeButton.keyEquivalentModifierMask = []
        removeButton.toolTip = "从暂存区移除所选项目（Delete）"
        clearButton.target = self
        clearButton.toolTip = "清空暂存区，保留所有原件"
        let header = NSStackView(views: [count, removeButton, clearButton])
        header.spacing = C.gap
        header.distribution = .fill
        copyButton.toolTip = "选择常用目录并确认复制（⇧⌘C）"
        copyButton.keyEquivalent = "c"
        copyButton.keyEquivalentModifierMask = [.command, .shift]
        note.setContentHuggingPriority(.defaultLow, for: .horizontal)
        note.lineBreakMode = .byTruncatingTail
        let footer = NSStackView(views: [note, copyButton])
        footer.spacing = C.gap
        footer.distribution = .fill
        note.font = .preferredFont(forTextStyle: .callout)
        note.textColor = .secondaryLabelColor
        empty.orientation = .vertical
        empty.spacing = C.gap
        let symbol = NSImageView()
        symbol.image = NSImage(systemSymbolName: C.symbol, accessibilityDescription: nil)
        symbol.symbolConfiguration = .init(pointSize: C.iconSize, weight: .regular)
        symbol.contentTintColor = .secondaryLabelColor
        empty.addArrangedSubview(symbol)
        empty.addArrangedSubview(NSTextField(labelWithString: "拖入文件或文件夹"))
        for view in [header, scroll, empty, footer] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: topAnchor, constant: C.inset),
            header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: C.inset),
            header.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -C.inset),
            scroll.topAnchor.constraint(equalTo: header.bottomAnchor, constant: C.gap),
            scroll.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            empty.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            empty.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
            footer.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: C.gap),
            footer.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            footer.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -C.inset)
        ])
    }

    @objc private func contentsChanged() {
        table.deselectAll(nil)
        refresh()
    }

    private var available: Bool { !isHidden && defaults.fileTrayAvailable }

    func refresh() {
        table.reloadData()
        empty.isHidden = !available || !store.items.isEmpty
        updateSelection()
    }

    func updateSelection() {
        copyButton.isHidden = !available || !defaults.trayCopyEnabled
        copyButton.isEnabled = !copyButton.isHidden && table.numberOfSelectedRows > 0 && !waitingForCopy
        note.stringValue = copyButton.isHidden ? "拖出只会复制。移除或清空不会删除原件。"
            : waitingForCopy ? "正在结束上次复制…" : "拖出只复制，清空不删原件。"
        let preview = available && defaults.canPreviewFromTray
        if preview && !waitingForCopy { note.stringValue = "空格预览 · 拖出只复制" }
        var help = preview ? "选中图片或 PDF 后按空格预览。拖出只会复制。" : ""
        if available && defaults.canUseTrayClipboard {
            if !waitingForCopy { note.stringValue = preview ? C.clipboardPreviewHint : C.clipboardHint }
            help += C.clipboardDetail
        }
        table.setAccessibilityHelp(help.isEmpty ? nil : help)
        guard available else {
            count.stringValue = ""
            removeButton.isEnabled = false
            clearButton.isEnabled = false
            return
        }
        let selected = table.numberOfSelectedRows
        count.stringValue = "\(store.items.count) 项" + (selected > 0 ? " · 已选 \(selected) 项" : "")
        removeButton.isEnabled = selected > 0
        clearButton.isEnabled = !store.items.isEmpty
    }

    func showClipboardResult(_ message: String) {
        note.stringValue = message
        NSAccessibility.post(element: note, notification: .announcementRequested,
                             userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }

    @objc private func removeSelection() {
        if available { store.remove(at: table.selectedRowIndexes) }
    }

    @objc private func clearAll() {
        if available { store.clear() }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { available ? store.items.count : 0 }
    func tableViewSelectionDidChange(_ notification: Notification) { updateSelection() }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard available, store.items.indices.contains(row),
              let url = store.dragURLs(at: [row])?.first else { return nil }
        return url as NSURL
    }

    func folderLabel(for url: URL) -> String {
        let parent = url.deletingLastPathComponent()
        let path = (parent.path as NSString).abbreviatingWithTildeInPath
        let components = (path as NSString).pathComponents
        guard components.count > 3 else { return path }
        let suffix = "/" + components.suffix(2).joined(separator: "/")
        let tail = suffix + "/" + url.lastPathComponent
        let ambiguous = store.items.contains { $0.url != url && $0.url.path.hasSuffix(tail) }
        return ambiguous ? path : "…" + suffix
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard available, store.items.indices.contains(row) else { return nil }
        let item = store.items[row]
        let cell = NSTableCellView()
        let icon = NSImageView()
        let name = NSTextField(labelWithString: item.url.lastPathComponent)
        let detail = NSTextField(labelWithString: folderLabel(for: item.url))
        if item.isAvailable {
            icon.image = NSWorkspace.shared.icon(forFile: item.url.path)
        } else {
            icon.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)
            icon.contentTintColor = .systemOrange
            name.stringValue = "已失效 · " + name.stringValue
        }
        cell.toolTip = item.url.path
        name.setAccessibilityHelp(item.url.path)
        cell.imageView = icon
        cell.textField = name
        name.lineBreakMode = .byTruncatingMiddle
        detail.lineBreakMode = .byTruncatingHead
        detail.font = .preferredFont(forTextStyle: .caption1)
        detail.textColor = .secondaryLabelColor
        let labels = NSStackView(views: [name, detail])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = C.lineGap
        let line = NSStackView(views: [icon, labels])
        line.spacing = C.gap
        line.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(line)
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: C.iconSize),
            icon.heightAnchor.constraint(equalToConstant: C.iconSize),
            line.leadingAnchor.constraint(equalTo: cell.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: cell.trailingAnchor),
            line.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }

    // Register the containing view so a drop also works on the empty state and margins.
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let operation = available && !(sender.draggingSource is FileTrayTable)
            ? FileDrop.operation(for: sender.draggingSourceOperationMask, pasteboard: sender.draggingPasteboard)
            : []
        scroll.layer?.borderColor = NSColor.controlAccentColor.cgColor
        scroll.layer?.borderWidth = operation.isEmpty ? 0 : C.dropBorderWidth
        return operation
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { scroll.layer?.borderWidth = 0 }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { draggingExited(sender) }
        guard !draggingUpdated(sender).isEmpty,
              let urls = FileDrop.urls(from: sender.draggingPasteboard) else { return false }
        return store.add(urls)
    }
}
