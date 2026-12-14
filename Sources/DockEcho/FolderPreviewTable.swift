import AppKit
import Carbon.HIToolbox
import UniformTypeIdentifiers

enum FolderCommand { case open, reveal }
enum FolderStep: Equatable { case child(URL), parent, root }

final class FolderPreviewTable: NSTableView, NSTableViewDataSource, NSTableViewDelegate {
    private typealias C = FolderPanelMetrics
    private(set) var items: [URL] = []
    private(set) var level: FolderLevel?
    private(set) var listRevision = 0
    private var browsing = false
    var onNavigate: ((FolderStep) -> Void)?
    var onDismiss: (() -> Void)?
    var onCommand: ((FolderCommand, URL) -> Void)?
    var canStartDrag: ((URL) -> Bool)?
    weak var trayStore: FileTrayStore?
    var onAddToTray: ((URL) -> Void)?
    var onUnavailable: (() -> Void)?
    var onPreviewKey: ((NSEvent) -> Bool)?
    var onSelectionChange: (() -> Void)?
    var keyWindow: (NSWindow) -> Bool = { $0.isKeyWindow }
    private var keyboardRequested = false
    var ownsKeyboard: Bool {
        guard keyboardRequested, let window, window.firstResponder === self else { return false }
        return keyWindow(window)
    }
    private var pressed: (row: Int, point: NSPoint)?
    private var checkingDrag = false
    private var generation = 0
    private let dragSource = FolderDragSource()
    var isDraggingFile: Bool { dragSource.onEnd != nil }
    lazy var startDrag: (NSDraggingItem, NSEvent, FolderDragSource) -> Void = { [weak self] item, event, source in
        _ = self?.beginDraggingSession(with: [item], event: event, source: source)
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        style = .plain
        headerView = nil
        backgroundColor = .clear
        intercellSpacing = .zero
        rowHeight = C.row
        focusRingType = .none
        addTableColumn(NSTableColumn(identifier: .init("file")))
        dataSource = self
        delegate = self
        setAccessibilityLabel("文件列表")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func replace(with files: [URL], level: FolderLevel? = nil, browsing: Bool = false) {
        listRevision += 1
        generation += 1
        pressed = nil
        checkingDrag = false
        dragSource.onEnd = nil
        // Never acquire focus on a hover, click, or late read. Keep an existing first
        // responder across navigation, including a loading, empty or failed destination.
        if !browsing || !ownsKeyboard { endKeyboardNavigation() }
        self.browsing = browsing
        self.level = level
        deselectAll(nil)
        items = files
        reloadData()
        scroll(.zero)
    }

    func restore(_ entry: FolderEntry, origin: NSPoint) {
        scroll(origin)
        guard level?.entry(entry.url) == entry, let row = items.firstIndex(of: entry.url) else { return }
        selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        if !visibleRect.intersects(rect(ofRow: row)) { scrollRowToVisible(row) }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("folderItem")
        let cell = makeView(withIdentifier: id, owner: self) as? FolderItemCell ?? FolderItemCell()
        cell.identifier = id
        let url = items[row]
        cell.configure(url, canEnter: url.hasDirectoryPath && level?.entry(url) != nil)
        cell.enter.target = self
        cell.enter.action = #selector(enter(_:))
        cell.reveal.target = self
        cell.reveal.action = #selector(reveal(_:))
        if let trayStore, let entry = level?.trayEntry(url) {
            let button = FolderTrayButton(entry: entry, store: trayStore)
            button.target = self
            button.action = #selector(addToTray(_:))
            cell.trayButton = button
        }
        return cell
    }

    func tableView(_ tableView: NSTableView, didRemove rowView: NSTableRowView, forRow row: Int) {
        (rowView.view(atColumn: 0) as? FolderItemCell)?.trayButton = nil
    }

    // The button handles its own press. A file label, icon and its padding are one drag target.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return hit is NSButton ? hit : self
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var needsPanelToBecomeKey: Bool { false }

    override func mouseDown(with event: NSEvent) {
        generation += 1
        checkingDrag = false
        let index = row(at: convert(event.locationInWindow, from: nil))
        guard items.indices.contains(index) else { pressed = nil; return }
        pressed = (index, event.locationInWindow)
        selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
    }

    override func mouseUp(with event: NSEvent) {
        defer { pressed = nil }
        guard let pressed, !checkingDrag,
              row(at: convert(event.locationInWindow, from: nil)) == pressed.row else { return }
        perform(.open, row: pressed.row)
    }

    override func mouseDragged(with event: NSEvent) {
        let point = event.locationInWindow
        guard let pressed, !checkingDrag,
              hypot(point.x - pressed.point.x, point.y - pressed.point.y) >= C.dragThreshold else { return }
        checkingDrag = true
        withAvailableItem(at: pressed.row) { table, url in
            guard table.pressed != nil, table.canStartDrag?(url) != false,
                  let cell = table.view(atColumn: 0, row: pressed.row, makeIfNecessary: false) as? FolderItemCell,
                  let item = cell.dragItem(for: url, in: table) else { return }
            table.pressed = nil
            table.dragSource.onEnd = { [weak table] in table?.onDismiss?() }
            table.startDrag(item, event, table.dragSource)
        }
    }

    @objc private func enter(_ sender: NSButton) {
        let index = row(for: sender)
        guard !isDraggingFile, items.indices.contains(index), let level, level.child(items[index]) != nil else { return }
        selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        onNavigate?(.child(items[index]))
    }

    @objc private func reveal(_ sender: NSButton) {
        perform(.reveal, row: row(for: sender))
    }

    @objc private func addToTray(_ sender: NSButton) {
        guard sender.isDescendant(of: self), !sender.isHiddenOrHasHiddenAncestor else { return }
        let index = row(for: sender)
        guard items.indices.contains(index),
              let cell = view(atColumn: 0, row: index, makeIfNecessary: false) as? FolderItemCell,
              cell.trayButton === sender else { return }
        addToTray(at: index)
    }

    func addSelectionToTray() {
        guard ownsKeyboard else { return }
        addToTray(at: selectedRow)
    }

    private func addToTray(at index: Int) {
        guard trayStore != nil, !isDraggingFile, pressed == nil, items.indices.contains(index) else { return }
        onAddToTray?(items[index])
    }

    private func perform(_ command: FolderCommand, row: Int) {
        withAvailableItem(at: row) { table, url in table.onCommand?(command, url) }
    }

    /// Recheck on demand, not while scrolling. A later press or a new list invalidates the operation.
    private func withAvailableItem(at row: Int, perform: @escaping (FolderPreviewTable, URL) -> Void) {
        guard items.indices.contains(row), items[row].isFileURL else { return }
        generation += 1
        let current = generation, url = items[row], level = self.level
        DispatchQueue.global(qos: .userInitiated).async {
            let available = level?.available(url) ?? FileManager.default.fileExists(atPath: url.path)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == current else { return }
                guard available else { self.onUnavailable?(); return }
                perform(self, url)
            }
        }
    }

    func tableViewSelectionDidChange(_ notification: Notification) { onSelectionChange?() }

    // NSTableView can decline focus with keyboard navigation disabled in System Settings.
    override var acceptsFirstResponder: Bool { keyboardRequested }

    func beginKeyboardNavigation() {
        guard let window else { return }
        if window.isVisible { window.makeKey() }
        keyboardRequested = true
        keyboardRequested = window.makeFirstResponder(self) && window.firstResponder === self
        if keyboardRequested, selectedRow < 0 { selectVisibleRow() }
    }

    func endKeyboardNavigation() {
        if window?.firstResponder === self { window?.makeFirstResponder(nil) }
        keyboardRequested = false
    }

    func selectVisibleRow() {
        let first = rows(in: visibleRect).location
        if items.indices.contains(first) { selectRowIndexes(IndexSet(integer: first), byExtendingSelection: false) }
    }

    override func keyDown(with event: NSEvent) {
        let focused = ownsKeyboard && event.window === window && pressed == nil && !isDraggingFile
        if browsing && !focused { return }
        if focused, onPreviewKey?(event) == true {
            generation += 1
            return
        }
        let page = max(1, Int(visibleRect.height / rowHeight))
        let next: Int
        switch Int(event.keyCode) {
        case kVK_Escape: onDismiss?(); return
        case kVK_Return, kVK_ANSI_KeypadEnter:
            perform(event.modifierFlags.contains(.command) ? .reveal : .open, row: selectedRow)
            return
        case kVK_Home: next = 0
        case kVK_End: next = items.count - 1
        case kVK_UpArrow: next = selectedRow - 1
        case kVK_DownArrow: next = selectedRow + 1
        case kVK_PageUp: next = selectedRow - page
        case kVK_PageDown: next = selectedRow + page
        default: super.keyDown(with: event); return
        }
        guard !items.isEmpty else { return }
        let row = min(max(next, 0), items.count - 1)
        selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        scrollRowToVisible(row)
    }
}

/// A drag advertises only public.file-url and never asks a receiver to move or remove the original.
final class FolderDragSource: NSObject, NSDraggingSource {
    let operation: NSDragOperation = .copy
    var onEnd: (() -> Void)?

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        operation
    }

    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        let finish = onEnd
        onEnd = nil
        finish?()
    }
}

class FolderButton: NSButton {
    init(symbol: String, label: String) {
        super.init(frame: .zero)
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        imagePosition = .imageOnly
        isBordered = false
        toolTip = label
        setAccessibilityLabel(label)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class FolderTrayButton: FolderButton {
    private let entry: FolderEntry
    private weak var store: FileTrayStore?

    init(entry: FolderEntry, store: FileTrayStore) {
        self.entry = entry
        self.store = store
        super.init(symbol: FolderTrayAction.symbol, label: "将“\(entry.url.lastPathComponent)”加入暂存")
        refusesFirstResponder = true
        NotificationCenter.default.addObserver(self, selector: #selector(refresh),
                                               name: FileTrayConstants.itemsChanged, object: store)
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    @objc private func refresh() {
        let staged = store?.items.contains(where: entry.matches) == true
        let symbol = staged ? FolderTrayAction.addedSymbol : FolderTrayAction.symbol
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        toolTip = staged ? "已暂存" : "加入暂存（\(FolderTrayAction.shortcut)）"
        setAccessibilityHelp(toolTip)
    }

    override func accessibilityPerformPress() -> Bool {
        guard isEnabled, !isHiddenOrHasHiddenAncestor, let panel = window as? FolderPreviewPanel,
              !panel.content.isPreviewing, let action, let target else { return false }
        return sendAction(action, to: target)
    }

    func retire() {
        NotificationCenter.default.removeObserver(self)
        isEnabled = false
        action = nil
        target = nil
        setAccessibilityLabel(nil)
        setAccessibilityHelp(nil)
        removeFromSuperview()
    }
}

private final class FolderItemCell: NSTableCellView {
    private typealias C = FolderPanelMetrics
    private let icon = NSImageView()
    private let name = NSTextField(labelWithString: "")
    let enter = FolderButton(symbol: "chevron.right", label: "进入子文件夹")
    let reveal = FolderButton(symbol: "magnifyingglass", label: "在访达中显示")
    // A recycled cell must never retarget a button retained by a pending mouse or AX press.
    var trayButton: FolderTrayButton? {
        didSet {
            oldValue?.retire()
            if let trayButton { addSubview(trayButton) }
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        name.lineBreakMode = .byTruncatingMiddle
        textField = name
        imageView = icon
        addSubview(icon)
        addSubview(name)
        addSubview(reveal)
        enter.refusesFirstResponder = true
        addSubview(enter)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func configure(_ url: URL, canEnter: Bool) {
        trayButton = nil
        enter.isHidden = !canEnter
        enter.toolTip = canEnter ? "进入“\(url.lastPathComponent)”（→）" : nil
        enter.setAccessibilityLabel(enter.toolTip)
        needsLayout = true
        // No file reads on the scrolling path. Use the type icon for visible rows only.
        let type = url.hasDirectoryPath ? UTType.folder : (UTType(filenameExtension: url.pathExtension) ?? .data)
        icon.image = NSWorkspace.shared.icon(for: type)
        name.stringValue = url.lastPathComponent
        reveal.setAccessibilityLabel("在访达中显示 \(url.lastPathComponent)")
        toolTip = url.path
    }

    func dragItem(for url: URL, in table: NSTableView) -> NSDraggingItem? {
        let reference = NSPasteboardItem()
        guard reference.setString(url.absoluteString, forType: .fileURL) else { return nil }
        let item = NSDraggingItem(pasteboardWriter: reference)
        item.setDraggingFrame(convert(icon.frame, to: table), contents: icon.image)
        return item
    }

    override func layout() {
        super.layout()
        icon.frame = NSRect(x: C.padding, y: (bounds.height - C.icon) / 2, width: C.icon, height: C.icon)
        let left = icon.frame.maxX + C.padding
        reveal.frame = NSRect(x: bounds.width - C.padding - C.button, y: (bounds.height - C.button) / 2,
                              width: C.button, height: C.button)
        enter.frame = reveal.frame
        if !enter.isHidden { reveal.frame.origin.x -= C.button }
        trayButton?.frame = reveal.frame.offsetBy(dx: -C.button, dy: 0)
        let trailing = trayButton?.frame.minX ?? reveal.frame.minX
        name.frame = NSRect(x: left, y: (bounds.height - C.title) / 2,
                            width: max(0, trailing - left - C.padding), height: C.title)
    }
}
