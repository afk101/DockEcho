import AppKit
import Carbon.HIToolbox
import UniformTypeIdentifiers

final class FolderPreviewTable: NSTableView, NSTableViewDataSource, NSTableViewDelegate {
    private typealias C = FolderPanelMetrics
    private(set) var items: [URL] = []
    var onDismiss: (() -> Void)?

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

    func replace(with files: [URL]) {
        deselectAll(nil)
        items = files
        reloadData()
        scroll(.zero)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("folderItem")
        let cell = makeView(withIdentifier: id, owner: self) as? FolderItemCell ?? FolderItemCell()
        cell.identifier = id
        cell.configure(items[row])
        return cell
    }

    func selectVisibleRow() {
        let first = rows(in: visibleRect).location
        if items.indices.contains(first) { selectRowIndexes(IndexSet(integer: first), byExtendingSelection: false) }
    }

    override func keyDown(with event: NSEvent) {
        let page = max(1, Int(visibleRect.height / rowHeight))
        let next: Int
        switch Int(event.keyCode) {
        case kVK_Escape: onDismiss?(); return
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

private final class FolderItemCell: NSTableCellView {
    private typealias C = FolderPanelMetrics
    private let icon = NSImageView()
    private let name = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        name.lineBreakMode = .byTruncatingMiddle
        textField = name
        imageView = icon
        addSubview(icon)
        addSubview(name)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func configure(_ url: URL) {
        // No file reads on the scrolling path. Use the type icon for visible rows only.
        let type = url.hasDirectoryPath ? UTType.folder : (UTType(filenameExtension: url.pathExtension) ?? .data)
        icon.image = NSWorkspace.shared.icon(for: type)
        name.stringValue = url.lastPathComponent
        toolTip = url.path
    }

    override func layout() {
        super.layout()
        icon.frame = NSRect(x: C.padding, y: (bounds.height - C.icon) / 2, width: C.icon, height: C.icon)
        let left = icon.frame.maxX + C.padding
        name.frame = NSRect(x: left, y: (bounds.height - C.title) / 2,
                            width: max(0, bounds.width - left - C.padding), height: C.title)
    }
}
