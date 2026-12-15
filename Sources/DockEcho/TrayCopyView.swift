import AppKit
import Carbon.HIToolbox

final class TrayCopyTable: NSTableView {
    var toggle: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if event.keyCode == kVK_Space, event.modifierFlags.intersection([.command, .option, .control]).isEmpty,
           let toggle {
            if !event.isARepeat { toggle() }
        } else {
            super.keyDown(with: event)
        }
    }
}

/// A page in the original nonactivating tray, not a second floating window or a modal event loop.
/// A direct drop uses the same review and results with a single, fixed destination.
final class TrayCopyView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    private typealias C = FileTrayConstants
    private typealias Layout = TrayCopyDefaults
    let table = TrayCopyTable()
    private let defaults: UserDefaults
    private let batch: TrayCopyBatch
    private var sources: [FileTrayItem]
    private var folders: [TrayCopyFolder]
    private let damaged: Bool
    private var checked = IndexSet()
    private var labels: [URL: String]
    private let heading = NSTextField(labelWithString: "")
    private let hint = NSTextField(wrappingLabelWithString: "")
    private let action = NSButton(title: "确认复制", target: nil, action: #selector(confirm))
    private let secondary = NSButton(title: "取消", target: nil, action: #selector(cancelOrBack))
    var back: (() -> Void)?
    var acceptsDrop: (() -> Bool)?
    private var fixed: Bool { batch.drop != nil }
    var catalogChanged: Bool { !fixed && !damaged && defaults.trayCopyFolders != folders }
    private var reviewing: Bool { batch.jobs.isEmpty }
    private var allowed: Bool { !isHidden && batch.permitted && back != nil }
    private var firstFolder: Int { sources.count + 2 }

    init(sources: [FileTrayItem], defaults: UserDefaults, batch: TrayCopyBatch) {
        self.sources = sources
        self.defaults = defaults
        self.batch = batch
        let saved = batch.drop.map { [$0.folder] } ?? defaults.trayCopyFolders
        damaged = saved == nil
        folders = saved ?? []
        labels = ProjectTarget.menuTitles(for: sources.map { ProjectTarget(url: $0.url, isFolder: false) }
            + folders.map { ProjectTarget(url: $0.url, isFolder: true) })
        super.init(frame: NSRect(origin: .zero, size: C.initialSize))
        if fixed { checked = [0] }
        configureLayout()
        batch.didChange = { [weak self] in self?.progress() }
        updateReview()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func configureLayout() {
        heading.font = SettingsWindowFont.label
        heading.lineBreakMode = fixed ? .byTruncatingMiddle : .byTruncatingTail
        let path = destinationPath()
        hint.font = .preferredFont(forTextStyle: .callout)
        hint.textColor = .secondaryLabelColor
        hint.setContentHuggingPriority(.defaultLow, for: .horizontal)
        hint.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        secondary.target = self
        action.target = self
        action.keyEquivalent = "\r"
        action.keyEquivalentModifierMask = []
        let footer = NSStackView(views: [hint, secondary, action])
        footer.spacing = C.gap
        footer.distribution = .fill
        let scroll = list()
        for view in [heading, path, scroll, footer].compactMap({ $0 }) {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
            view.leadingAnchor.constraint(equalTo: leadingAnchor, constant: C.inset).isActive = true
            view.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -C.inset).isActive = true
        }
        path?.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: C.lineGap).isActive = true
        NSLayoutConstraint.activate([
            heading.topAnchor.constraint(equalTo: topAnchor, constant: C.inset),
            scroll.topAnchor.constraint(equalTo: (path ?? heading).bottomAnchor, constant: C.gap),
            footer.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: C.gap),
            footer.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -C.inset)
        ])
    }

    /// Keep the full destination available even when the last source row is far offscreen.
    private func destinationPath() -> NSTextField? {
        guard let drop = batch.drop else { return nil }
        let path = NSTextField(labelWithString: drop.folder.url.path)
        path.font = .preferredFont(forTextStyle: .callout)
        path.textColor = .secondaryLabelColor
        path.lineBreakMode = .byTruncatingMiddle
        path.toolTip = path.stringValue
        path.setAccessibilityHelp(path.stringValue)
        path.isSelectable = true
        heading.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        path.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return path
    }

    private func list() -> NSScrollView {
        table.headerView = nil
        table.style = .inset
        table.intercellSpacing = .zero
        table.backgroundColor = .controlBackgroundColor
        table.addTableColumn(NSTableColumn(identifier: Layout.columnID))
        if fixed {
            table.setAccessibilityLabel("待复制的文件")
        } else {
            table.setAccessibilityLabel("所选文件与目标目录。用方向键选择目录，按空格勾选。")
            table.toggle = { [weak self] in self?.toggleSelection() }
        }
        table.delegate = self
        table.dataSource = self
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = table
        scroll.wantsLayer = true
        scroll.layer?.cornerRadius = C.radius
        scroll.layer?.cornerCurve = .continuous
        scroll.layer?.masksToBounds = true
        return scroll
    }

    private func updateReview() {
        if let drop = batch.drop {
            heading.stringValue = "复制 \(sources.count) 个文件到「\(drop.folder.url.lastPathComponent)」？"
            action.title = "只复制"
            secondary.keyEquivalent = "\u{1b}"
            secondary.keyEquivalentModifierMask = []
            hint.stringValue = "保留原件，同名跳过。"
            return
        }
        heading.stringValue = checked.isEmpty
            ? "选择复制位置" : "\(sources.count) 个文件 → \(checked.count) 个目录，共 \(sources.count * checked.count) 项"
        action.isEnabled = !checked.isEmpty
        action.isHidden = folders.isEmpty
        if damaged { hint.stringValue = Layout.damaged }
        else if folders.isEmpty { hint.stringValue = "请先在「文件与暂存」中添加常用目录。" }
        else { hint.stringValue = "保留原件，同名跳过。" }
    }

    private func toggleSelection() {
        guard allowed, reviewing, !folders.isEmpty else { return }
        let row = max(firstFolder, table.selectedRow)
        let index = row - firstFolder
        guard folders.indices.contains(index) else { return }
        table.selectRowIndexes([row], byExtendingSelection: false)
        table.scrollRowToVisible(row)
        setChecked(index, to: !checked.contains(index))
        table.reloadData(forRowIndexes: [row], columnIndexes: [0])
    }

    @objc private func toggle(_ sender: NSButton) {
        guard allowed, reviewing, sender.isDescendant(of: table) else { return }
        setChecked(sender.tag, to: sender.state == .on)
    }

    private func setChecked(_ index: Int, to value: Bool) {
        guard folders.indices.contains(index) else { return }
        if value { checked.insert(index) } else { checked.remove(index) }
        updateReview()
    }

    @objc private func confirm() {
        guard allowed, reviewing, !catalogChanged else { return }
        if fixed && acceptsDrop?() != true { back?(); return }
        guard batch.submit(sources: sources, folders: checked.map { folders[$0] }) else { return }
        action.isEnabled = false
        action.isHidden = true
        table.toggle = nil
        table.deselectAll(nil)
        table.setAccessibilityLabel("逐项复制结果")
        table.reloadData()
        table.scrollRowToVisible(0)
        window?.makeFirstResponder(table)
        progress()
    }

    @objc func cancelOrBack() {
        guard allowed else { return }
        if batch.running { batch.cancel() } else { back?() }
    }

    private func progress() {
        guard allowed, !reviewing else { return }
        let done = batch.results.count
        if batch.running {
            heading.stringValue = "正在复制  \(done) / \(batch.jobs.count)"
            secondary.title = batch.stopping ? "正在取消…" : "取消余项"
            secondary.isEnabled = !batch.stopping
            hint.stringValue = "已开始的复制可能完成，成功的副本会保留。"
            if done > 0 { table.reloadData(forRowIndexes: [done - 1], columnIndexes: [0]) }
        } else {
            let copied = batch.results.filter { $0 == .copied }.count
            let skipped = batch.results.filter { $0 == .skipped }.count
            let cancelled = batch.results.filter { $0 == .cancelled }.count
            let failed = done - copied - skipped - cancelled
            heading.stringValue = "成功 \(copied) · 跳过 \(skipped) · 失败 \(failed)" + (cancelled > 0 ? " · 取消 \(cancelled)" : "")
            secondary.title = fixed ? "完成" : "返回暂存"
            secondary.isEnabled = true
            hint.stringValue = fixed ? "原件保留，未覆盖同名文件。" : "原件和暂存列表不变。"
            table.reloadData()
        }
    }

    func retire() {
        isHidden = true
        back = nil
        acceptsDrop = nil
        batch.retire()
        action.isEnabled = false
        action.target = nil
        action.action = nil
        secondary.target = nil
        secondary.action = nil
        clearLabels(in: self)
        table.toggle = nil
        sources.removeAll()
        folders.removeAll()
        checked.removeAll()
        labels.removeAll()
        table.reloadData()
    }

    // Clear help text and button actions even when AppKit retains a row during dismissal.
    private func clearLabels(in view: NSView) {
        view.toolTip = nil
        view.setAccessibilityHelp(nil)
        if let text = view as? NSTextField { text.stringValue = "" }
        if let button = view as? NSButton {
            button.setAccessibilityLabel(nil)
            button.target = nil
            button.action = nil
        }
        view.subviews.forEach { clearLabels(in: $0) }
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        guard !isHidden else { return 0 }
        if !reviewing { return batch.jobs.count }
        return fixed ? sources.count : firstFolder + folders.count
    }

    private func isHeader(_ row: Int) -> Bool { reviewing && !fixed && (row == 0 || row == firstFolder - 1) }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        if !reviewing { return Layout.statusHeight }
        return isHeader(row) ? Layout.headerHeight : Layout.rowHeight
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        !reviewing || fixed || row >= firstFolder
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard !isHidden, batch.permitted, row >= 0, row < numberOfRows(in: tableView) else { return nil }
        if !reviewing { return resultCell(row) }
        if isHeader(row) {
            let label = NSTextField(labelWithString: row == 0 ? "所选文件 · \(sources.count)" : "勾选目标目录")
            label.font = .preferredFont(forTextStyle: .headline)
            label.textColor = .secondaryLabelColor
            return label
        }
        if row < firstFolder {
            let url = sources[fixed ? row : row - 1].url
            return cell(name: title(url), detail: TrayCopyLabels.path(url.deletingLastPathComponent()),
                        help: url.path, icon: symbol("doc", tint: .secondaryLabelColor))
        }
        let index = row - firstFolder
        let url = folders[index].url
        let button = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggle(_:)))
        button.tag = index
        button.state = checked.contains(index) ? .on : .off
        button.setAccessibilityLabel("复制到 \(title(url))")
        button.setAccessibilityHelp(url.path)
        return cell(name: title(url), detail: TrayCopyLabels.path(url), help: url.path, icon: button)
    }

    private func title(_ url: URL) -> String { labels[url] ?? url.lastPathComponent }

    private func symbol(_ name: String, tint: NSColor) -> NSImageView {
        let view = NSImageView()
        view.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        view.contentTintColor = tint
        return view
    }

    private func resultCell(_ row: Int) -> NSView {
        let job = batch.jobs[row]
        let file = job.source.url, folder = job.folder.url
        let status: String, image: NSImageView
        switch batch.results.indices.contains(row) ? batch.results[row] : nil {
        case .copied: status = "已复制"; image = symbol("checkmark.circle.fill", tint: .systemGreen)
        case .skipped: status = "同名跳过"; image = symbol("equal.circle", tint: .secondaryLabelColor)
        case .cancelled: status = "已取消"; image = symbol("minus.circle", tint: .secondaryLabelColor)
        case .failed(let issue): status = "失败：\(issue.rawValue)"; image = symbol("exclamationmark.triangle.fill", tint: .systemOrange)
        case nil: status = "等待结果"; image = symbol("clock", tint: .secondaryLabelColor)
        }
        return cell(name: fixed ? title(file) : "\(title(file))  →  \(title(folder))", detail: status,
                    help: "\(file.path)\n→ \(folder.path)\n\(status)", icon: image)
    }

    private func cell(name: String, detail: String, help: String, icon: NSView) -> NSTableCellView {
        let view = NSTableCellView()
        let label = NSTextField(labelWithString: name)
        let caption = NSTextField(labelWithString: detail)
        label.lineBreakMode = .byTruncatingMiddle
        caption.lineBreakMode = reviewing ? .byTruncatingMiddle : .byWordWrapping
        caption.maximumNumberOfLines = reviewing ? 1 : 2
        caption.font = .preferredFont(forTextStyle: .caption1)
        caption.textColor = .secondaryLabelColor
        label.setAccessibilityHelp(help)
        view.toolTip = help
        view.textField = label
        let lines = NSStackView(views: [label, caption])
        lines.orientation = .vertical
        lines.alignment = .leading
        lines.spacing = C.lineGap
        let line = NSStackView(views: [icon, lines])
        line.spacing = C.gap
        line.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(line)
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: Layout.iconSize),
            icon.heightAnchor.constraint(equalToConstant: Layout.iconSize),
            line.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            line.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
        return view
    }
}
