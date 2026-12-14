import AppKit

/// Nothing is registered in the main menu or as a global shortcut.
final class SettingsSearchWindow: NSWindow {
    weak var search: SettingsSidebarSearch?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, (!isVisible || isKeyWindow), (event.window == nil || event.window === self),
           event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command,
           event.charactersIgnoringModifiers?.lowercased() == "f",
           (firstResponder as? NSTextView)?.hasMarkedText() != true,
           search?.focus() == true { return true }
        return super.performKeyEquivalent(with: event)
    }
}

@MainActor
final class SettingsSidebarSearch: NSObject, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private typealias Style = SettingsSearchStyle
    private let field = NSSearchField()
    private let scope = NSSegmentedControl(labels: Style.scopes, trackingMode: .selectOne, target: nil, action: nil)
    private let table = ResultTable()
    private let empty = NSTextField(wrappingLabelWithString: Style.empty)
    private let notice = NSTextField(wrappingLabelWithString: "")
    private weak var scroll: NSScrollView?
    private weak var categories: NSTableView?
    private var rows: [SettingsSearchItem] = []
    private var pendingFeedback: DispatchWorkItem?
    private var lastFeedback: String?
    var begin: (() -> Void)?
    var choose: ((SettingsSearchItem) -> Void)?
    var shouldAnnounceResults: (NSWindow) -> Bool = {
        $0.isVisible && $0.isKeyWindow && NSWorkspace.shared.isVoiceOverEnabled
    }
    var postAccessibility = NSAccessibility.post(element:notification:userInfo:)
    var protected = false { didSet { updateAvailability() } }
    var recording = false { didSet { updateAvailability() } }
    var transferring = false { didSet { updateAvailability() } }

    private var available: Bool {
        !protected && !recording && !transferring && field.window?.attachedSheet == nil
    }

    func announce(_ message: String, in window: NSWindow) {
        postAccessibility(window, .announcementRequested, [.announcement: message,
                                                            .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }

    // Let AppKit handle a focused table. Only supplement the field editor, never move focus.
    private var feedbackWindow: NSWindow? {
        guard available, scroll?.documentView === table, let window = field.window,
              let editor = field.currentEditor() as? NSTextView, window.firstResponder === editor,
              !editor.hasMarkedText(), shouldAnnounceResults(window) else { return nil }
        return window
    }

    @objc func cancelFeedback() {
        cancelPendingFeedback()
        lastFeedback = nil
    }

    private func cancelPendingFeedback() {
        pendingFeedback?.cancel()
        pendingFeedback = nil
    }

    private func scheduleFeedback(after delay: TimeInterval) {
        guard feedbackWindow != nil else { cancelFeedback(); return }
        pendingFeedback?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.deliverFeedback() }
        pendingFeedback = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    // Read the live selection at delivery. Never retain the query or a rendered control's value.
    private func deliverFeedback() {
        pendingFeedback = nil
        guard let window = feedbackWindow else { lastFeedback = nil; return }
        guard let text = Style.feedback(scope: scope.selectedSegment, rows: rows, selected: table.selectedRow),
              text != lastFeedback else { return }
        lastFeedback = text
        announce(text, in: window)
    }

    func install(in pane: NSView, below heading: NSView, scroll: NSScrollView, categories: NSTableView) {
        self.scroll = scroll
        self.categories = categories
        NotificationCenter.default.addObserver(self, selector: #selector(cancelFeedback),
                                               name: NSApplication.willTerminateNotification, object: NSApp)
        field.identifier = .init(Style.prefix + "search")
        field.setAccessibilityLabel(Style.field)
        field.setAccessibilityHelp(Style.help)
        field.toolTip = Style.help
        field.maximumRecents = 0
        field.recentsAutosaveName = nil
        field.searchMenuTemplate = nil
        field.delegate = self
        scope.segmentDistribution = .fillEqually
        scope.selectedSegment = 0
        scope.controlSize = .small
        scope.target = self
        scope.action = #selector(changeScope)
        scope.setAccessibilityLabel(Style.scope)
        notice.font = .preferredFont(forTextStyle: .callout)
        notice.isHidden = true

        let stack = NSStackView(views: [field, scope, notice])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = SettingsWindowLayout.iconGap
        stack.translatesAutoresizingMaskIntoConstraints = false
        pane.addSubview(stack)
        for control in [field, scope, notice] as [NSControl] {
            control.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            control.widthAnchor.constraint(equalToConstant: SettingsWindowLayout.sidebarWidth
                - 2 * SettingsWindowLayout.rowInset).isActive = true
        }
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            stack.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: SettingsWindowLayout.rowSpacing),
            scroll.topAnchor.constraint(equalTo: stack.bottomAnchor, constant: SettingsWindowLayout.iconGap)
        ])
        configureResults(in: pane, scroll: scroll)
        updateAvailability()
    }

    private func configureResults(in pane: NSView, scroll: NSScrollView) {
        table.headerView = nil
        table.style = .inset
        table.selectionHighlightStyle = .regular
        table.backgroundColor = .clear
        table.rowHeight = Style.resultHeight
        table.allowsEmptySelection = false
        table.setAccessibilityLabel(Style.results)
        table.addTableColumn(NSTableColumn(identifier: .init("setting")))
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(openResult)
        table.cancel = { [weak self] in self?.cancel() }
        empty.isHidden = true
        empty.font = .preferredFont(forTextStyle: .callout)
        empty.textColor = .secondaryLabelColor
        empty.alignment = .center
        empty.translatesAutoresizingMaskIntoConstraints = false
        pane.addSubview(empty)
        NSLayoutConstraint.activate([
            empty.topAnchor.constraint(equalTo: scroll.topAnchor, constant: SettingsWindowLayout.rowInset),
            empty.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            empty.widthAnchor.constraint(lessThanOrEqualTo: scroll.widthAnchor,
                                         constant: -2 * SettingsWindowLayout.rowInset)
        ])
    }

    private func updateAvailability() {
        let enabled = !protected && !recording && !transferring
        // Disabling the field first detaches AppKit’s shared editor with its draft still in memory.
        if !enabled && field.isEnabled { clear() }
        field.isEnabled = enabled
        scope.isEnabled = enabled
        field.placeholderString = protected ? "演示保护中" : (enabled ? "搜索设置  ⌘F" : "搜索已暂停")
    }

    @discardableResult
    func focus() -> Bool {
        guard available, let window = field.window, window.makeFirstResponder(field) else { return false }
        field.selectText(nil)
        return true
    }

    func clear(resetScope: Bool = true) {
        cancelFeedback()
        if let editor = field.currentEditor() as? NSTextView {
            editor.inputContext?.discardMarkedText()
            editor.string = ""
            editor.undoManager?.removeAllActions(withTarget: editor)
            field.abortEditing()
            editor.string = ""
        }
        field.stringValue = ""
        field.recentSearches = []
        if resetScope { scope.selectedSegment = 0 }
        if scroll?.documentView === table { reload("") } else { explain() }
    }

    private func cancel() {
        clear(resetScope: false)
        field.window?.makeFirstResponder(categories)
    }

    func explain(_ text: String = "") {
        notice.stringValue = text
        notice.isHidden = text.isEmpty
        // A two-line hint shortens the sidebar after navigation. Keep the
        // selection visible even on the last pages at the minimum window size.
        if !text.isEmpty, let categories, categories.selectedRow >= 0 {
            field.window?.contentView?.layoutSubtreeIfNeeded()
            categories.scrollRowToVisible(categories.selectedRow)
        }
    }

    @objc private func changeScope() {
        guard available else { return }
        reload(field.stringValue)
        focus()
        scheduleFeedback(after: Style.queryDelay)
    }

    func controlTextDidChange(_ notification: Notification) {
        guard available, (field.currentEditor() as? NSTextView)?.hasMarkedText() != true else {
            cancelFeedback()
            return
        }
        reload(field.stringValue)
        scheduleFeedback(after: Style.queryDelay)
    }

    // A scope switch also ends and restarts editing. Keep the last result for deduplication.
    func controlTextDidEndEditing(_ notification: Notification) { cancelPendingFeedback() }

    func searchFieldDidEndSearching(_ sender: NSSearchField) {
        if sender.stringValue.isEmpty {
            cancelFeedback()
            reload("")
        }
    }

    private func reload(_ query: String) {
        explain()
        let active = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let page = categories.flatMap { table in
            SettingsCategory.allCases.indices.contains(table.selectedRow) ? SettingsCategory.allCases[table.selectedRow] : nil
        }
        rows = active ? SettingsSearchIndex.results(for: query, in: scope.selectedSegment == 1 ? page : nil) : []
        empty.isHidden = !active || !rows.isEmpty
        let document = active ? table : categories
        if scroll?.documentView !== document {
            if active { begin?() }
            scroll?.documentView = document
            document?.sizeToFit()
        }
        table.reloadData()
        if !rows.isEmpty { select(0) }
        if !active, let categories, categories.selectedRow >= 0 { categories.scrollRowToVisible(categories.selectedRow) }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        guard available, !textView.hasMarkedText() else { return false }
        switch command {
        case #selector(NSResponder.moveUp(_:)): moveSelection(-1)
        case #selector(NSResponder.moveDown(_:)): moveSelection(1)
        case #selector(NSResponder.insertNewline(_:)): openResult()
        case #selector(NSResponder.cancelOperation(_:)): cancel()
        default: return false
        }
        return true
    }

    private func moveSelection(_ offset: Int) {
        let previous = table.selectedRow
        select(previous + offset)
        if previous != table.selectedRow { scheduleFeedback(after: Style.selectionDelay) }
    }

    private func select(_ proposed: Int) {
        guard !rows.isEmpty else { return }
        let row = max(0, min(proposed, rows.count - 1))
        table.selectRowIndexes([row], byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }

    @objc private func openResult() {
        guard available, (field.currentEditor() as? NSTextView)?.hasMarkedText() != true,
              rows.indices.contains(table.selectedRow) else { return }
        let item = rows[table.selectedRow]
        cancel()
        choose?(item)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard rows.indices.contains(row) else { return nil }
        return ResultCell(item: rows[row])
    }
}

private final class ResultTable: NSTableView {
    var cancel: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        switch event.charactersIgnoringModifiers {
        case "\r", "\u{3}": sendAction(action, to: target)
        case "\u{1b}": cancel?()
        default: super.keyDown(with: event)
        }
    }
}

private final class ResultCell: NSTableCellView {
    private let title = NSTextField(labelWithString: "")
    private let path = NSTextField(labelWithString: "")

    init(item: SettingsSearchItem) {
        super.init(frame: .zero)
        identifier = .init(item.id)
        toolTip = item.label
        setAccessibilityLabel(item.label)
        title.stringValue = item.title
        title.font = SettingsWindowFont.supporting
        title.lineBreakMode = .byTruncatingTail
        textField = title
        path.stringValue = item.path
        path.font = .preferredFont(forTextStyle: .caption1)
        path.lineBreakMode = .byTruncatingMiddle
        path.textColor = .secondaryLabelColor
        for label in [title, path] {
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            label.translatesAutoresizingMaskIntoConstraints = false
            addSubview(label)
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: SettingsSearchStyle.inset).isActive = true
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -SettingsSearchStyle.inset).isActive = true
        }
        title.bottomAnchor.constraint(equalTo: centerYAnchor).isActive = true
        path.topAnchor.constraint(equalTo: centerYAnchor, constant: SettingsSearchStyle.inset / 2).isActive = true
    }

    required init?(coder: NSCoder) { nil }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet {
            title.textColor = backgroundStyle == .emphasized ? .alternateSelectedControlTextColor : .labelColor
            path.textColor = backgroundStyle == .emphasized ? .alternateSelectedControlTextColor : .secondaryLabelColor
        }
    }
}
