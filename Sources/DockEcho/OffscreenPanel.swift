import AppKit

/// One transient picker. Late apps append; the selected row keeps its own AX reference.
final class OffscreenPanel: SearchPanel, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private let cells = NSHashTable<NSTableCellView>.weakObjects()
    private var all = [OffscreenWindow]()
    private(set) var filtered = [OffscreenWindow]()
    private(set) var loading = true
    private var partial = false
    var onChoose: ((OffscreenWindow) -> Void)?

    init(frame: NSRect, keepSize: Bool) {
        super.init(frame: frame, scope: keepSize ? "本屏 · 仅原大小" : "移回本屏",
                   placeholder: "找回屏外窗口", results: "完全在屏外的可移动窗口",
                   hint: "↑↓ 选择   ↩ 移回   esc 取消")
        query.delegate = self
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(click)
        updateStatus()
    }

    func unavailable(_ message: String) {
        loading = false
        empty.stringValue = message
        status.stringValue = "未读取窗口"
    }

    func append(_ items: [OffscreenWindow]?, finished: Bool) {
        guard loading else { return }
        loading = !finished
        if let items {
            all.append(contentsOf: items)
            filtered.append(contentsOf: matches(items))
            table.noteNumberOfRowsChanged()
            if table.selectedRow == -1 { select(0) }
        } else { partial = true }
        updateStatus()
    }

    private func matches(_ items: [OffscreenWindow]) -> [OffscreenWindow] {
        let terms = query.stringValue.split(whereSeparator: \.isWhitespace)
        return items.filter { row in
            terms.allSatisfy { row.title.localizedStandardContains($0) || row.window.owner.name.localizedStandardContains($0) }
        }
    }

    private func updateStatus() {
        status.stringValue = "\(filtered.count) 个窗口" + (loading ? " · 查找中" : partial ? " · 部分结果" : "")
        empty.isHidden = !filtered.isEmpty
        if loading { empty.stringValue = "正在查找屏外窗口…" }
        else if !all.isEmpty { empty.stringValue = "没有匹配的窗口" }
        else { empty.stringValue = partial ? "未找到可移回的窗口，部分应用未响应" : "当前桌面没有可移回的屏外窗口" }
    }

    func controlTextDidChange(_ obj: Notification) {
        guard !all.isEmpty else { return }
        filtered = matches(all)
        table.reloadData()
        select(0)
        updateStatus()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        navigate(command, in: textView) { self.choose(self.table.selectedRow) }
    }

    @objc private func click() { choose(table.clickedRow) }

    private func choose(_ index: Int) {
        guard filtered.indices.contains(index) else { return }
        onChoose?(filtered[index])
    }

    func numberOfRows(in tableView: NSTableView) -> Int { filtered.count }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { WindowResultHighlight() }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let item = filtered[row], rect = item.original
        let size = String(format: "%.0f × %.0f", rect.width, rect.height)
        let origin = String(format: "(%.0f, %.0f)", rect.minX, rect.minY)
        let badge = "#\(item.window.target.windowID)" + (item.resizing ? " · 会缩小" : "")
        let cell = WindowSearchResult.cell(app: item.window.owner, title: item.title,
                                          screenLabel: "\(size)  ·  \(origin)", badge: badge)
        cell.toolTip = "\(item.window.owner.name) · \(item.title)\n原位置 \(origin) · \(size) · \(badge)"
        cells.add(cell)
        return cell
    }

    override func clear() {
        onChoose = nil
        loading = false
        all.removeAll()
        filtered.removeAll()
        empty.stringValue = ""
        status.stringValue = ""
        func scrub(_ view: NSView) {
            (view as? NSTextField)?.stringValue = ""
            view.subviews.forEach(scrub)
        }
        for cell in cells.allObjects {
            cell.toolTip = nil
            cell.imageView?.image = nil
            scrub(cell)
        }
        super.clear()
    }
}
