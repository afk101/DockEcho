import AppKit
import Carbon.HIToolbox

final class FolderPreviewPanel: DockPopoverPanel {
    private typealias C = FolderPanelMetrics
    let content = FolderPreviewView()

    init() {
        super.init(content: content)
        // Hover never takes keyboard focus. Only the explicit keyboard button requests it.
        becomesKeyOnlyIfNeeded = true
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { true }

    override func resignKey() {
        super.resignKey()
        content.table.endKeyboardNavigation()
        if content.isPreviewing { content.fileView.onClose?() }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        content.handleFindKey(event) || super.performKeyEquivalent(with: event)
    }

    static func frame(visible: NSRect, anchor: NSRect, edge: DockOrientation, count: Int,
                      previewing: Bool = false, filtering: Bool = false) -> NSRect? {
        let bounds = visible.insetBy(dx: C.margin, dy: C.margin)
        var left = bounds.minX, right = bounds.maxX, bottom = bounds.minY
        switch edge {
        case .bottom: bottom = max(bottom, anchor.maxY + C.margin)
        case .left: left = max(left, anchor.maxX + C.margin)
        case .right: right = min(right, anchor.minX - C.margin)
        }
        let width = min(previewing ? FolderFileLayout.width : C.width, right - left)
        let chrome = C.header + C.padding + (filtering && !previewing ? C.filterBar : 0)
        let capacity = Int((bounds.maxY - bottom - chrome) / C.row)
        guard width >= C.minimumWidth, capacity > 0 else { return nil }
        let rows = min(previewing ? C.visibleRows : max(count, 1), C.visibleRows, capacity)
        let height = chrome + CGFloat(rows) * C.row
        let x = edge == .bottom ? min(max(anchor.midX - width / 2, left), right - width)
            : (edge == .left ? left : right - width)
        let y = edge == .bottom ? bottom : min(max(anchor.midY - height / 2, bottom), bounds.maxY - height)
        return NSRect(x: x, y: y, width: width, height: height)
    }
}

final class FolderPreviewView: NSVisualEffectView, NSSearchFieldDelegate {
    private typealias C = FolderPanelMetrics
    private let title = NSTextField(labelWithString: "")
    private let caption = NSTextField(labelWithString: "")
    private let message = NSTextField(labelWithString: "")
    private let keyboard = FolderButton(symbol: "keyboard", label: "用键盘浏览")
    private let back = FolderButton(symbol: "chevron.left", label: "返回上一级")
    private let root = FolderButton(symbol: "chevron.left.2", label: "返回起始文件夹")
    private let search = NSSearchField()
    private var filter: FolderLevelFilter?
    private var sort = FolderPreviewDefaults.defaultSort
    var query: String { filter?.query ?? "" }
    let scroll = NSScrollView()
    let table = FolderPreviewTable()
    let fileView = FolderFileView()
    var isPreviewing: Bool { !fileView.isHidden }
    var onPreview: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        material = .popover
        blendingMode = .behindWindow
        state = .active
        applyDockPopoverCorners()
        layer?.cornerCurve = .continuous
        title.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        title.lineBreakMode = .byTruncatingMiddle
        caption.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        caption.textColor = .secondaryLabelColor
        caption.lineBreakMode = .byTruncatingTail
        message.textColor = .secondaryLabelColor
        message.alignment = .center
        search.isHidden = true
        search.placeholderString = "筛选本层  ⌘F"
        search.setAccessibilityLabel("筛选本层")
        search.maximumRecents = 0
        search.recentsAutosaveName = nil
        search.searchMenuTemplate = nil
        search.delegate = self
        fileView.isHidden = true
        table.onPreviewKey = { [weak self] event in self?.handlePreviewKey(event) ?? false }
        keyboard.target = self
        keyboard.action = #selector(focusList)
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = false
        scroll.documentView = table
        table.onUnavailable = { [weak self] in
            guard let self else { return }
            if self.filter != nil { self.table.onDismiss?() } else { self.showUnavailable() }
        }
        for button in [back, root] {
            button.target = self
            button.action = #selector(goBack(_:))
            button.refusesFirstResponder = true
            button.isHidden = true
        }
        [title, caption, keyboard, back, root, search, scroll, message, fileView].forEach { addSubview($0) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.borderColor = NSColor.separatorColor.cgColor
            layer?.backgroundColor = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
                ? NSColor.windowBackgroundColor.cgColor : nil
        }
    }

    override func layout() {
        super.layout()
        if isPreviewing {
            // Do not resize, hide or rebuild the first-responder list while inspecting a file.
            fileView.frame = bounds
            return
        }
        var top = bounds.height - C.header
        let center = top + C.header / 2
        let inset = 2 * C.padding
        keyboard.frame = NSRect(x: bounds.width - inset - C.button, y: center - C.button / 2,
                                width: C.button, height: C.button)
        var textStart = inset
        for button in [back, root] where !button.isHidden {
            button.frame = NSRect(x: textStart - C.padding, y: keyboard.frame.minY, width: C.button, height: C.button)
            textStart += C.button
        }
        let labelWidth = max(0, keyboard.frame.minX - textStart - C.padding)
        let baseline = center + (C.caption - C.title) / 2
        title.frame = NSRect(x: textStart, y: baseline, width: labelWidth, height: C.title)
        caption.frame = NSRect(x: textStart, y: baseline - C.caption, width: labelWidth, height: C.caption)
        if !search.isHidden {
            let height = min(C.filterBar - C.padding, search.intrinsicContentSize.height)
            search.frame = NSRect(x: inset, y: top - height, width: bounds.width - 2 * inset, height: height)
            top -= C.filterBar
        }
        message.frame = NSRect(x: C.padding, y: (top + C.padding - C.title) / 2,
                               width: bounds.width - inset, height: C.title)
        scroll.frame = NSRect(x: C.padding, y: C.padding, width: bounds.width - inset, height: max(0, top - C.padding))
        scroll.hasVerticalScroller = CGFloat(table.numberOfRows) * C.row > scroll.frame.height
        scroll.verticalScroller?.controlSize = .small
        table.tableColumns.first?.width = scroll.contentSize.width
    }

    func show(folder: URL, items: [URL]?, sort: FolderSort, previewFiles: Bool = false,
              level: FolderLevel? = nil, parents: [URL] = [], loading: Bool = false,
              filterScope: FolderFilterScope? = nil) {
        let editing = search.currentEditor() != nil
        resetFilter()
        self.sort = sort
        if let filterScope, let items, level != nil {
            filter = FolderLevelFilter(items: items, scope: filterScope)
            search.toolTip = "\(filterScope.title)。用空格分隔多个词，按 ↓ 选择，Esc 清空或关闭。"
            search.setAccessibilityHelp(search.toolTip)
        }
        let browsing = level?.allowsNavigation == true || !parents.isEmpty || loading
        configure(back, label: parents.last.map { "返回“\($0.lastPathComponent)”（←）" })
        configure(root, label: parents.count > 1 ? "返回起始文件夹“\(parents[0].lastPathComponent)”" : nil)
        let space = previewFiles ? "空格预览，" : ""
        let arrows = browsing ? "↑ ↓ 选择，→ 进入，← 返回，" : "方向键选择，"
        let find = filter == nil ? "" : "⌘F 筛选本层，"
        let tray = table.trayStore == nil ? "" : "\(FolderTrayAction.shortcut) 加入暂存，"
        let escape = filter == nil ? "Esc 关闭" : "Esc 清空或关闭"
        keyboard.toolTip = "用键盘浏览：\(find)\(arrows)\(space)\(tray)回车打开，⌘ 回车在访达中显示，\(escape)"
        table.setAccessibilityHelp(keyboard.toolTip)
        title.stringValue = folder.lastPathComponent
        title.toolTip = folder.path
        title.setAccessibilityHelp(folder.path)
        updateCount(items?.count)
        message.stringValue = loading ? "正在读取…" : (items == nil ? "无法读取此文件夹" : "没有可显示的项目")
        table.replace(with: items ?? [], level: level, browsing: browsing || filter != nil)
        scroll.isHidden = table.numberOfRows == 0 && !browsing && filter == nil
        if editing, let window, table.keyWindow(window) { table.beginKeyboardNavigation() }
        message.isHidden = table.numberOfRows > 0
        setPreviewing(false)
    }

    private func configure(_ button: FolderButton, label: String?) {
        button.toolTip = label
        button.setAccessibilityLabel(label)
        button.isHidden = label == nil
    }

    @objc private func goBack(_ sender: NSButton) {
        guard !sender.isHidden, !table.isDraggingFile else { return }
        table.onNavigate?(sender === back ? .parent : .root)
    }

    func setPreviewing(_ visible: Bool) {
        fileView.reset()
        fileView.isHidden = !visible
        title.isHidden = visible
        caption.isHidden = visible
        search.isHidden = visible || filter == nil
        for button in [back, root] { button.isHidden = visible || button.toolTip == nil }
        keyboard.isHidden = visible || scroll.isHidden
        scroll.alphaValue = visible ? 0 : 1
        needsLayout = true
    }

    func showUnavailable() {
        caption.stringValue = "项目已移走或不可用"
        caption.toolTip = caption.stringValue
    }

    func showTrayStatus(_ status: String, file: URL) {
        caption.stringValue = "\(status) · \(file.lastPathComponent)"
        caption.toolTip = "\(status) · \(file.path)"
        NSAccessibility.post(element: caption, notification: .announcementRequested,
                             userInfo: [.announcement: caption.stringValue,
                                        .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }

    func clear() {
        resetFilter()
        setPreviewing(false)
        title.stringValue = ""
        title.toolTip = nil
        title.setAccessibilityHelp(nil)
        configure(back, label: nil)
        configure(root, label: nil)
        caption.stringValue = ""
        caption.toolTip = nil
        message.stringValue = ""
        table.trayStore = nil
        table.replace(with: [])
    }

    @objc private func focusList() { table.beginKeyboardNavigation() }

    private func handlePreviewKey(_ event: NSEvent) -> Bool {
        if handleFindKey(event) { return true }
        let key = Int(event.keyCode)
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if !isPreviewing, key == kVK_ANSI_T, modifiers == .control, table.trayStore != nil {
            if !event.isARepeat { table.addSelectionToTray() }
            return true
        }
        if isPreviewing, key == kVK_ANSI_Equal, modifiers == [.shift] {
            fileView.zoom(inward: true)
            return true
        }
        guard modifiers.isEmpty else { return false }
        if key == kVK_Space, !event.modifierFlags.contains(.function), let onPreview {
            if !event.isARepeat, table.selectedRow >= 0 { onPreview() }
            return true
        }
        // File mode owns both arrows even if decoding failed or the PDF is at its edge.
        if !isPreviewing {
            if key == kVK_Escape, !query.isEmpty {
                if !event.isARepeat { clearQuery() }
                return true
            }
            return handleFolderKey(key, repeatKey: event.isARepeat)
        }
        switch key {
        case kVK_Escape: fileView.onClose?()
        case kVK_LeftArrow, kVK_RightArrow: fileView.turnPage(by: key == kVK_LeftArrow ? -1 : 1)
        case kVK_ANSI_Minus, kVK_ANSI_Equal: fileView.zoom(inward: key == kVK_ANSI_Equal)
        default: return false
        }
        return true
    }

    private func handleFolderKey(_ key: Int, repeatKey: Bool) -> Bool {
        guard key == kVK_LeftArrow || key == kVK_RightArrow, table.level?.allowsNavigation == true || !back.isHidden else {
            return false
        }
        if repeatKey { return true }
        if key == kVK_LeftArrow {
            goBack(back)
        } else if table.items.indices.contains(table.selectedRow) {
            let url = table.items[table.selectedRow]
            if url.hasDirectoryPath, table.level?.entry(url) != nil { table.onNavigate?(.child(url)) }
        }
        return true
    }
}

extension FolderPreviewView {
    fileprivate func handleFindKey(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, let window, event.window === window, !search.isHidden, !table.isDraggingFile,
              event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command,
              event.charactersIgnoringModifiers?.lowercased() == "f",
              table.ownsKeyboard || (search.currentEditor() != nil && table.keyWindow(window)),
              (search.currentEditor() as? NSTextView)?.hasMarkedText() != true,
              window.makeFirstResponder(search) else { return false }
        search.selectText(nil)
        return true
    }

    func controlTextDidChange(_ notification: Notification) { syncQuery() }

    func searchFieldDidEndSearching(_ sender: NSSearchField) {
        if sender.stringValue.isEmpty { syncQuery() }
    }

    private func syncQuery() {
        guard !search.isHidden, (search.currentEditor() as? NSTextView)?.hasMarkedText() != true,
              search.stringValue != query else { return }
        applyFilter(search.stringValue)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        guard !search.isHidden, !textView.hasMarkedText() else { return false }
        switch command {
        case #selector(moveDown(_:)): focusList()
        case #selector(cancelOperation(_:)):
            if query.isEmpty { table.onDismiss?() } else { clearQuery() }
        default: return false
        }
        return true
    }

    private func clearQuery() {
        search.currentEditor()?.string = ""
        search.stringValue = ""
        applyFilter("")
    }

    private func resetFilter() {
        guard filter != nil else { return }
        filter = nil
        if let editor = search.currentEditor() as? NSTextView {
            editor.inputContext?.discardMarkedText()
            editor.string = ""
            search.abortEditing()
            editor.string = ""
        }
        search.stringValue = ""
        search.recentSearches = []
        search.toolTip = nil
        search.setAccessibilityHelp(nil)
        window?.undoManager?.removeAllActions()
    }

    func restore(_ entry: FolderEntry, origin: NSPoint, query: String) {
        guard filter != nil, !query.isEmpty else { table.restore(entry, origin: origin); return }
        search.stringValue = query
        applyFilter(query, restoring: (entry, origin))
    }

    private func applyFilter(_ text: String, restoring point: (FolderEntry, NSPoint)? = nil) {
        guard let filter else { return }
        filter.match(text) { [weak self] rows in
            guard let self else { return }
            self.showMatches(rows)
            if let point {
                self.table.restore(point.0, origin: point.1)
            } else if self.table.ownsKeyboard {
                self.table.selectVisibleRow()
            }
        }
        // 等待大目录时不让旧行继续响应点击、打开或拖出。
        if filter.pending { showMatches([]) }
    }

    private func showMatches(_ rows: [URL]) {
        guard let filter, let level = table.level else { return }
        table.replace(with: rows, level: level, browsing: true)
        updateCount(rows.count)
        message.stringValue = filter.pending ? "正在筛选…" : (filter.items.isEmpty ? "没有可显示的项目" : "没有匹配的项目")
        message.isHidden = !rows.isEmpty
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    private func updateCount(_ count: Int?) {
        if let filter, !query.isEmpty, let count {
            let matches = filter.pending ? "…" : count.formatted()
            caption.stringValue = "\(matches)/\(filter.items.count.formatted()) 项 · \(sort.title)"
        } else {
            caption.stringValue = count.map { "\($0.formatted()) 项 · \(sort.title)" } ?? "文件夹"
        }
        caption.toolTip = caption.stringValue
    }
}
