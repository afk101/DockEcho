import AppKit
import Carbon.HIToolbox

/// The text editor owns keyboard focus. A nonactivating panel borrows it without
/// activating DockEcho or having to guess which previous window to raise on Escape.
class SearchPanel: NSPanel {
    private typealias C = WindowSearchLayout
    let query = NSTextField()
    let table = NSTableView()
    let status = NSTextField(labelWithString: "")
    let empty = NSTextField(wrappingLabelWithString: "")
    let scope = NSTextField(labelWithString: "")
    var revision = 0
    var onDismiss: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    static func placement(in visible: NSRect, rows: CGFloat = WindowSearchLayout.rows) -> NSRect? {
        let area = visible.insetBy(dx: C.inset, dy: C.inset)
        let width = min(area.width, C.width)
        let height = min(area.height, C.header + C.footer + C.row * min(rows, C.rows) + C.inset * 2)
        guard width >= C.minimum.width, height >= C.minimum.height else { return nil }
        return NSRect(x: floor(area.midX - width / 2), y: floor(area.midY - height / 2), width: width, height: height)
    }

    init(frame: NSRect, scope: String, placeholder: String, results: String, hint: String,
         filters: [NSButton] = [], actionButton: NSButton? = nil) {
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
        self.scope.stringValue = scope
        query.placeholderString = placeholder
        query.setAccessibilityLabel(placeholder)
        table.setAccessibilityLabel(results)
        configureHeader(surface, actionButton: actionButton)
        configureResults(surface)
        configureFooter(surface, hint: hint, filters: filters)
        initialFirstResponder = query
    }

    private func configureHeader(_ surface: NSView, actionButton: NSButton?) {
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
        query.font = .systemFont(ofSize: C.headingSize)
        query.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let header = NSStackView(views: [icon, query])
        if let actionButton, frame.width < C.compactWidth {
            let actions = NSStackView(views: [scope, actionButton])
            actions.orientation = .vertical
            actions.spacing = C.labelGap
            // Keep the scope centered when the selection hides its action.
            actions.setHuggingPriority(.required, for: .vertical)
            header.addArrangedSubview(actions)
        } else {
            header.addArrangedSubview(scope)
            if let actionButton { header.addArrangedSubview(actionButton) }
        }
        header.spacing = C.inset
        pinBar(header, to: surface, height: C.header, top: true)
    }

    private func configureFooter(_ surface: NSView, hint: String, filters: [NSButton]) {
        let help = NSTextField(labelWithString: hint)
        for label in [help, status] {
            label.font = .preferredFont(forTextStyle: .callout)
            label.textColor = .secondaryLabelColor
        }
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let footer = NSStackView(views: [status, NSView()] + filters + [help])
        if let last = filters.last {
            footer.setCustomSpacing(C.horizontalInset, after: last)
            help.isHidden = frame.width < C.compactWidth
        }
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
        table.addTableColumn(NSTableColumn(identifier: .init("result")))
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = table
        empty.alignment = .center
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
            empty.widthAnchor.constraint(lessThanOrEqualTo: scroll.widthAnchor, constant: -C.horizontalInset),
            empty.centerYAnchor.constraint(equalTo: scroll.centerYAnchor)
        ])
    }

    func clear() {
        revision &+= 1
        onDismiss = nil
        query.delegate = nil
        query.currentEditor()?.string = ""
        query.abortEditing()
        query.stringValue = ""
        scope.stringValue = ""
        undoManager?.removeAllActions()
        table.reloadData()
        orderOut(nil)
    }

    override func resignKey() {
        super.resignKey()
        onDismiss?()
    }

    override func cancelOperation(_ sender: Any?) { onDismiss?() }

    func navigate(_ command: Selector, in textView: NSTextView, onReturn: () -> Void) -> Bool {
        guard !textView.hasMarkedText() else { return false }
        switch command {
        case #selector(moveUp(_:)): select(table.selectedRow - 1)
        case #selector(moveDown(_:)): select(table.selectedRow + 1)
        case #selector(insertNewline(_:)): onReturn()
        case #selector(cancelOperation(_:)): onDismiss?()
        default: return false
        }
        return true
    }

    func select(_ index: Int) {
        guard (0..<table.numberOfRows).contains(index) else { return }
        revision &+= 1
        table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        table.scrollRowToVisible(index)
    }
}

final class WindowSearchPanel: SearchPanel, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private let destination: String
    private let scopeName: String
    private let locationMode: WindowSearchLocationMode
    private let rankMatches: Bool
    private let highlightMatches: Bool
    private var titleCounts = [String: Int]()
    private var ordinals = [CGWindowID: String]()
    let localOnly = WindowSearchPanel.filterButton("仅本屏", key: WindowSearchDefaults.localFilterKey)
    let minimizedOnly = WindowSearchPanel.filterButton("仅最小化", key: WindowSearchDefaults.minimizedFilterKey)
    private(set) var all: [WindowSearchResult] = []
    private typealias Row = (result: WindowSearchResult, rank: WindowSearchQuery.Rank)
    private var filtered = [Row]()
    private var search = WindowSearchQuery("")
    // Only an explicit selection follows the same AX member across edits.
    // Editing releases the order lock, not the identity of a surviving choice.
    private enum Selection { case automatic, retained, frozen }
    private var selection = Selection.automatic
    private(set) var loading = true
    var onChoose: ((WindowSearchResult) -> Void)?
    var onMove: ((WindowSearchResult) -> Void)?
    var onMinimize: ((WindowSearchResult) -> Void)?
    let minimizeButton: NSButton?
    private var minimizingRevision: Int?

    init(frame: NSRect, frontOnly: Bool, destination: String, moveHere: Bool = false,
         minimize: Bool = false,
         locationMode: WindowSearchLocationMode = UserDefaults.standard.windowSearchLocation,
         rankMatches: Bool = WindowSearchDefaults.rankByDefault,
         highlightMatches: Bool = WindowSearchDefaults.highlightByDefault,
         focusDirection: WindowMoveDirection? = nil) {
        self.locationMode = locationMode
        self.rankMatches = rankMatches
        self.highlightMatches = highlightMatches
        self.destination = destination
        scopeName = focusDirection?.focusTitle ?? (frontOnly ? "仅前台应用" : "全部应用")
        let compact = frame.width < WindowSearchLayout.compactWidth
        let moveHint = frame.width < WindowSearchLayout.width ? "↩ 打开   ⌥↩ 移至本屏" : "↑↓ 选择   ↩ 打开   ⌥↩ 移至本屏   esc 取消"
        let hint = moveHere ? moveHint : "↑↓ 选择    ↩ 打开    esc 取消"
        minimizeButton = minimize ? NSButton(title: WindowSearchDefaults.minimizeButton, target: nil,
                                             action: #selector(clickMinimize)) : nil
        let focusing = focusDirection != nil
        let placeholder = (moveHere || minimize || focusing) && compact ? "搜索窗口" : "应用名或窗口标题"
        super.init(frame: frame, scope: scopeName, placeholder: placeholder,
                   results: focusing ? scopeName : "当前桌面的窗口",
                   hint: focusing ? ShortcutConstants.focusHint : hint,
                   filters: focusing ? [] : [localOnly, minimizedOnly], actionButton: minimizeButton)
        var actions = [NSAccessibilityCustomAction]()
        var help = [String]()
        if moveHere {
            help.append(WindowSearchDefaults.moveHelp)
            actions.append(NSAccessibilityCustomAction(name: "将选中窗口移至本屏") { [weak self] in
                self?.moveSelected() ?? false
            })
        }
        if let button = minimizeButton {
            button.target = self
            button.controlSize = .small
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
            button.toolTip = WindowSearchDefaults.minimizeHelp
            button.setAccessibilityLabel(WindowSearchDefaults.minimizeAction)
            button.setAccessibilityHelp(WindowSearchDefaults.minimizeHelp)
            help.append(WindowSearchDefaults.minimizeHelp)
            actions.append(NSAccessibilityCustomAction(name: WindowSearchDefaults.minimizeAction) { [weak self] in
                self?.minimizeSelected() ?? false
            })
        }
        if !actions.isEmpty {
            query.setAccessibilityHelp(help.joined(separator: " "))
            query.setAccessibilityCustomActions(actions)
        }
        localOnly.target = self
        minimizedOnly.target = self
        query.setAccessibilityLabel("搜索窗口")
        query.delegate = self
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clickRow)
        updateStatus()
    }

    private static func filterButton(_ title: String, key: String) -> NSButton {
        let button = NSButton(checkboxWithTitle: "\(title) ⌘\(key)", target: nil, action: #selector(changeFilter))
        button.controlSize = .small
        button.setAccessibilityLabel(title)
        button.keyEquivalent = key
        button.keyEquivalentModifierMask = .command
        return button
    }

    @objc private func changeFilter() {
        refilter()
        if query.currentEditor() == nil { makeFirstResponder(query) }
    }

    override func clear() {
        onChoose = nil
        onMove = nil
        onMinimize = nil
        minimizeButton?.isEnabled = false
        all.removeAll()
        ordinals.removeAll()
        filtered.removeAll()
        search = WindowSearchQuery("")
        selection = .automatic
        titleCounts.removeAll()
        if locationMode != .off { refreshLocationCells() }
        super.clear()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        navigate(command, in: textView, onReturn: choose)
    }

    var editingQuery: Bool {
        guard let editor = query.currentEditor() as? NSTextView else { return false }
        return firstResponder === editor && !editor.hasMarkedText()
    }

    // Modified Return normally belongs to the editor. Keep that path when disabled
    // and never consume a key the input method needs to commit marked text.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown,
           Int(event.keyCode) == kVK_Return || Int(event.keyCode) == kVK_ANSI_KeypadEnter,
           editingQuery {
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift, .function])
            if flags == .control, onMinimize != nil {
                if !event.isARepeat { _ = minimizeSelected() }
                return
            }
            if flags == .option, onMove != nil {
                if !event.isARepeat { _ = moveSelected() }
                return
            }
        }
        super.sendEvent(event)
    }

    private func moveSelected() -> Bool {
        guard let onMove, let selected, (query.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return false }
        selection = .frozen
        revision &+= 1
        updateMinimizeButton()
        onMove(selected)
        return true
    }

    @objc private func clickMinimize() { _ = minimizeSelected() }

    private func updateMinimizeButton() {
        minimizeButton?.isEnabled = selected?.window.isMinimized == false && minimizingRevision != revision
    }

    private func minimizeSelected() -> Bool {
        guard let onMinimize, let selected, minimizeButton?.isEnabled == true else { return false }
        if query.currentEditor() == nil { makeFirstResponder(query) }
        guard editingQuery else { return false }
        selection = .frozen
        revision &+= 1
        minimizingRevision = revision
        updateMinimizeButton()
        scope.stringValue = "正在核对…"
        onMinimize(selected)
        return true
    }

    func isMinimizing(_ result: WindowSearchResult, revision expected: Int) -> Bool {
        revision == expected && minimizingRevision == expected && selected?.window.isSame(as: result.window) == true
    }

    func finishMinimize(_ outcome: SearchWindowMinimize.Outcome, for result: WindowSearchResult) {
        minimizingRevision = nil
        defer { updateMinimizeButton() }
        switch outcome {
        case .unavailable: explain("无法最小化此窗口")
        case .unconfirmed: explain("未能确认，请检查窗口")
        case .confirmed:
            // Keep the field editor and scroll position. Both arrays must reflect the
            // same AX member when the user subsequently changes text or filters.
            let window = result.window
            guard let index = all.firstIndex(where: { $0.window.isSame(as: window) }),
                  let row = filtered.firstIndex(where: { $0.result.window.isSame(as: window) }) else { return }
            let minimized = WindowInfo(element: window.element, windowID: window.windowID, pid: window.pid,
                                       title: window.title, isMinimized: true)
            let updated = WindowSearchResult(app: result.app, window: minimized, source: result.source,
                                             screenLabel: result.screenLabel)
            all[index] = updated
            filtered[row].result = updated
            table.reloadData(forRowIndexes: IndexSet(integer: row), columnIndexes: IndexSet(integer: 0))
            explain("已最小化")
        }
    }

    func explain(_ reason: String) {
        scope.stringValue = reason
        NSAccessibility.post(element: self, notification: .announcementRequested,
                             userInfo: [.announcement: reason, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        revision &+= 1
        if selected != nil {
            selection = .frozen
        } else if selection == .frozen {
            // An explicit deselection releases the lock without arming Return.
            reorder(keeping: nil, selectFirst: false)
        }
        updateMinimizeButton()
        scope.stringValue = scopeName
    }

    /// The adjacent display is a closed batch. Number each original member
    /// once, not by its filtered position or by the current AX order.
    func listAdjacent(_ results: [WindowSearchResult]) {
        for group in Dictionary(grouping: results, by: \.displayTitle).values where group.count > 1 {
            for (index, result) in group.enumerated() {
                ordinals[result.window.windowID] = "同名 \(index + 1)/\(group.count)"
            }
        }
        append(results, finished: true)
    }

    func append(_ results: [WindowSearchResult], finished: Bool) {
        loading = !finished
        all.append(contentsOf: results)
        var added = matches(results)
        if rankMatches, selection != .frozen { added.sort { $0.rank < $1.rank } }
        let needsReorder = selection != .frozen && (added.first?.rank ?? .contains) < (filtered.last?.rank ?? .exact)
        filtered.append(contentsOf: added)
        if locationMode == .duplicates { countTitles(added) }
        if needsReorder {
            reorder(keeping: selection == .retained ? selected : nil)
            updateStatus()
            return
        }
        // Late applications append in place once a choice or action has been made.
        if locationMode == .duplicates, !added.isEmpty {
            refreshLocationCells()
        }
        if locationMode == .off || added.isEmpty {
            table.noteNumberOfRowsChanged()
        } else {
            // noteNumberOfRowsChanged alone can leave an already visible empty row without a cell.
            let rows = IndexSet(integersIn: (filtered.count - added.count)..<filtered.count)
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0
                table.insertRows(at: rows, withAnimation: [])
            }
        }
        if table.selectedRow == -1 {
            select(0)
            selection = .automatic
        }
        updateStatus()
    }

    private func countTitles(_ rows: [Row]) {
        for row in rows { titleCounts[row.result.displayTitle, default: 0] += 1 }
    }

    // Paint late twins in place. Never reload the selection or invalidate a pending Return.
    private func refreshLocationCells() {
        table.enumerateAvailableRowViews { view, row in
            guard let cell = view.view(atColumn: 0) as? WindowSearchLocationCell else { return }
            if self.filtered.indices.contains(row) {
                self.updateLocation(cell, for: self.filtered[row].result)
            } else {
                cell.show(nil)
                cell.toolTip = nil
            }
        }
    }

    private func updateLocation(_ cell: WindowSearchLocationCell, for result: WindowSearchResult) {
        guard cell.diagram.location == nil else { return }
        if locationMode == .all || titleCounts[result.displayTitle, default: 0] > 1 {
            cell.show(result.location)
        }
    }

    private func matches(_ results: [WindowSearchResult]) -> [Row] {
        let local = localOnly.state == .on
        let minimized = minimizedOnly.state == .on
        return results.compactMap {
            guard (!local || $0.source == destination), (!minimized || $0.window.isMinimized),
                  $0.matches(search.terms) else { return nil }
            return ($0, rankMatches ? search.rank(of: $0) : .contains)
        }
    }

    private func updateStatus() {
        updateMinimizeButton()
        status.stringValue = "\(filtered.count) 个窗口" + (loading ? " · 查找中" : "")
        empty.isHidden = !filtered.isEmpty
        empty.stringValue = loading ? "正在查找窗口…" : (all.isEmpty ? "当前桌面没有可搜索的窗口" : "没有匹配的窗口")
    }

    private var selected: WindowSearchResult? {
        filtered.indices.contains(table.selectedRow) ? filtered[table.selectedRow].result : nil
    }

    func controlTextDidChange(_ obj: Notification) { refilter() }

    private func refilter() {
        revision &+= 1
        scope.stringValue = scopeName
        let previous = rankMatches && selection == .automatic ? nil : selected
        search = WindowSearchQuery(query.stringValue)
        filtered = matches(all)
        if locationMode == .duplicates {
            titleCounts.removeAll(keepingCapacity: true)
            countTitles(filtered)
        }
        reorder(keeping: previous)
        updateStatus()
    }

    private func reorder(keeping previous: WindowSearchResult?, selectFirst: Bool = true) {
        selection = .automatic
        if rankMatches { filtered.sort { $0.rank < $1.rank } }
        table.reloadData()
        if let previous, let row = filtered.firstIndex(where: { $0.result.window.isSame(as: previous.window) }) {
            select(row)
            selection = .retained
        } else if selectFirst {
            select(0)
            selection = .automatic
        }
    }

    @objc private func clickRow() {
        guard filtered.indices.contains(table.clickedRow) else { return }
        select(table.clickedRow)
        choose()
    }

    private func choose() {
        guard let selected else { return }
        selection = .frozen
        revision &+= 1
        onChoose?(selected)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { filtered.count }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { WindowResultHighlight() }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        // AppKit can ask for a stale row during a layout pass; don't expose a different result.
        guard filtered.indices.contains(row) else { return nil }
        let result = filtered[row].result
        let slot = locationMode != .off && result.location != nil && !result.window.isMinimized
        let cell = result.cell(reserveLocation: slot, search: highlightMatches ? search : nil,
                               ordinal: ordinals[result.window.windowID])
        cell.toolTip = cell.textField?.stringValue
        if let cell = cell as? WindowSearchLocationCell { updateLocation(cell, for: result) }
        return cell
    }
}

private extension WindowSearchQuery {
    @MainActor func emphasize(_ original: String, in field: NSTextField) {
        let hits = highlights(in: original)
        guard !hits.isEmpty, let font = field.font else { return }
        let text = NSMutableAttributedString(attributedString: field.attributedStringValue)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.boldSystemFont(ofSize: font.pointSize),
            // Yellow stays bright in Dark Mode; labelColor would turn the match white.
            .foregroundColor: NSColor.black,
            .backgroundColor: NSColor.systemYellow.withAlphaComponent(WindowSearchLayout.matchOpacity)
        ]
        for range in hits.rangeView { text.addAttributes(attributes, range: NSRange(range)) }
        field.attributedStringValue = text
    }
}

extension WindowSearchResult {
    fileprivate var displayTitle: String { window.title.isEmpty ? WindowSearchDefaults.untitled : window.title }

    /// Search and pins show the same origin and restoration state.
    @MainActor func cell(reserveLocation: Bool = false, search: WindowSearchQuery? = nil,
                         ordinal: String? = nil) -> NSTableCellView {
        Self.cell(app: app, title: window.title, screenLabel: screenLabel,
                  badge: window.isMinimized ? "已最小化" : ordinal, reserveLocation: reserveLocation, search: search)
    }

    @MainActor static func cell(app: WindowSearchApp, title name: String, screenLabel: String,
                                badge: String?, reserveLocation: Bool = false,
                                search: WindowSearchQuery? = nil) -> NSTableCellView {
        typealias C = WindowSearchLayout
        let cell = reserveLocation ? WindowSearchLocationCell() : NSTableCellView()
        let title = NSTextField(labelWithString: name.isEmpty ? WindowSearchDefaults.untitled : name)
        title.font = SettingsWindowFont.label
        let detail = NSTextField(labelWithString: "\(app.name)  ·  \(screenLabel)")
        detail.font = .preferredFont(forTextStyle: .callout)
        detail.textColor = .labelColor
        for label in [title, detail] {
            label.lineBreakMode = .byTruncatingMiddle
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        // Neither the untitled placeholder nor the appended screen label is searchable.
        search?.emphasize(name, in: title)
        search?.emphasize(app.name, in: detail)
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
        if let badge {
            let marker = NSTextField(labelWithString: badge)
            marker.font = .preferredFont(forTextStyle: .callout)
            marker.setContentCompressionResistancePriority(.required, for: .horizontal)
            content.addArrangedSubview(marker)
        }
        if let row = cell as? WindowSearchLocationCell {
            row.diagram.setContentCompressionResistancePriority(.required, for: .horizontal)
            row.diagram.setContentHuggingPriority(.required, for: .horizontal)
            content.addArrangedSubview(NSView())
            content.setCustomSpacing(0, after: labels)
            content.addArrangedSubview(row.diagram)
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
