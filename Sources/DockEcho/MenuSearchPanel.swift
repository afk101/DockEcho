import AppKit

/// A lookup, not a launcher: no row action and no forwarding key events to the target.
final class MenuSearchPanel: SearchPanel, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private var all = [MenuCommand]()
    private(set) var filtered = [MenuCommand]()
    private let cells = NSHashTable<MenuCommandCell>.weakObjects()
    private var partial = false
    private(set) var loading = true
    var copyShortcut: ((String) -> Bool)?

    init(frame: NSRect, application: String) {
        let hint = frame.width < MenuSearchLayout.compactWidth
            ? "⌘C 复制快捷键   esc 关闭" : "↑↓ 选择    ⌘C 复制快捷键    esc 关闭"
        super.init(frame: frame, scope: application, placeholder: "搜索菜单命令", results: "应用菜单命令", hint: hint)
        scope.lineBreakMode = .byTruncatingMiddle
        scope.toolTip = application
        scope.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        scope.widthAnchor.constraint(lessThanOrEqualToConstant: frame.width * MenuSearchLayout.scopeFraction).isActive = true
        query.delegate = self
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(returnToQuery)
        empty.stringValue = "正在读取菜单…"
        status.stringValue = "只读"
    }

    func display(_ result: MenuSearchResult) {
        guard loading else { return }
        loading = false
        switch result {
        case .commands(let rows, let partial):
            guard !rows.isEmpty else { empty.stringValue = "没有可搜索的菜单命令"; return }
            all = rows
            self.partial = partial
            filter()
        case .noAccess:
            empty.stringValue = "需要辅助功能权限。\n请在系统设置中允许 DockEcho，再重新搜索。"
        case .unreadable:
            empty.stringValue = "没有可读取的常用菜单。\n请在原应用中查看。"
        case .timedOut:
            empty.stringValue = "读取菜单超时，请稍后重新搜索。"
        }
    }

    func controlTextDidChange(_ obj: Notification) { filter() }

    private func filter() {
        guard !all.isEmpty else { return }
        let terms = query.stringValue.split(whereSeparator: \.isWhitespace)
        filtered = all.filter { $0.matches(terms) }
        table.reloadData()
        select(0)
        empty.isHidden = !filtered.isEmpty
        empty.stringValue = "没有匹配的命令"
        status.stringValue = "\(filtered.count) 项 · " + (partial ? "部分结果" : "常用菜单")
        status.toolTip = "仅列出可读取的常用菜单。请在原应用中执行命令。"
    }

    @objc private func returnToQuery() { makeFirstResponder(query) }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        navigate(command, in: textView) { [weak self] in
            guard let self, !self.filtered.isEmpty else { return }
            self.status.stringValue = "请在原菜单执行"
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // Selected or composing text still belongs to the field editor.
        if event.type == .keyDown, event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           event.charactersIgnoringModifiers?.lowercased() == "c",
           let editor = query.currentEditor() as? NSTextView, !editor.hasMarkedText(), editor.selectedRange().length == 0 {
            copy(at: table.selectedRow)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    @objc private func copyClicked(_ sender: NSButton) {
        let index = table.row(for: sender)
        guard filtered.indices.contains(index), sender.title == filtered[index].shortcut else { return }
        select(index)
        copy(at: index)
    }

    private func copy(at index: Int) {
        guard filtered.indices.contains(index), let copyShortcut else { return }
        guard let key = filtered[index].shortcut else { status.stringValue = "未提供快捷键"; return }
        let copied = copyShortcut(key)
        if self.copyShortcut != nil { status.stringValue = copied ? "已复制 \(key)" : "未能复制" }
    }

    override func clear() {
        copyShortcut = nil
        loading = false
        scope.toolTip = nil
        empty.stringValue = ""
        status.stringValue = ""
        status.toolTip = nil
        all.removeAll()
        filtered.removeAll()
        cells.allObjects.forEach { $0.clear() }
        super.clear()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { filtered.count }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { WindowResultHighlight() }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = MenuCommandCell(filtered[row])
        cell.key.target = self
        cell.key.action = #selector(copyClicked(_:))
        cells.add(cell)
        return cell
    }
}

final class MenuCommandCell: NSTableCellView {
    private typealias C = WindowSearchLayout
    let key = NSButton()
    let path = NSTextField(labelWithString: "")
    let state = NSTextField(labelWithString: "")

    init(_ command: MenuCommand) {
        super.init(frame: .zero)
        let title = NSTextField(labelWithString: command.name)
        title.font = SettingsWindowFont.label
        title.textColor = command.enabled == false ? .secondaryLabelColor : .labelColor
        title.setAccessibilityLabel(command.path)
        toolTip = command.path
        path.stringValue = command.parents.joined(separator: " › ")
        state.stringValue = command.availability
        for label in [path, state] {
            label.font = .preferredFont(forTextStyle: .callout)
            label.textColor = .secondaryLabelColor
        }
        for label in [title, path] {
            label.lineBreakMode = .byTruncatingMiddle
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        key.bezelStyle = .recessed
        key.attributedTitle = NSAttributedString(string: command.shortcut ?? MenuSearchLayout.missingShortcut,
            attributes: [.font: NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .medium),
                         .foregroundColor: NSColor.labelColor])
        key.isEnabled = command.shortcut != nil
        key.toolTip = command.shortcut.map { "复制快捷键 " + $0 }
        key.setAccessibilityLabel(key.toolTip ?? "未提供快捷键")
        for view in [key, state] { view.setContentCompressionResistancePriority(.required, for: .horizontal) }
        let names = NSStackView(views: [title, path])
        let details = NSStackView(views: [key, state])
        for column in [names, details] {
            column.orientation = .vertical
            column.alignment = column === names ? .leading : .trailing
            column.spacing = C.labelGap
        }
        let line = NSStackView(views: [names, NSView(), details])
        line.spacing = C.inset
        line.translatesAutoresizingMaskIntoConstraints = false
        addSubview(line)
        textField = title
        NSLayoutConstraint.activate([
            line.leadingAnchor.constraint(equalTo: leadingAnchor, constant: C.inset),
            line.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -C.inset),
            line.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func clear() {
        textField?.stringValue = ""
        textField?.setAccessibilityLabel(nil)
        toolTip = nil
        path.stringValue = ""
        state.stringValue = ""
        key.title = ""
        key.setAccessibilityLabel(nil)
        key.toolTip = nil
        key.action = nil
        key.target = nil
        key.isEnabled = false
    }
}
