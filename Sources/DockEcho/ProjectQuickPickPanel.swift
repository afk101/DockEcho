import AppKit
import Carbon.HIToolbox
import Combine

/// A menu belongs to one app and one unprotected interval. A changed scope
/// invalidates it instead of fetching a new history in the middle of a search.
struct ProjectQuickPickSnapshot {
    let collection: AppProjects
    let items: [ProjectQuickPickItem]
    private let request: PresentationRequest
    private typealias Scope = (nameOnly: Bool, pinning: Bool, limit: Int, recents: Bool?, newWindow: Bool)
    private let scope: Scope

    init(_ collection: AppProjects, items: [ProjectQuickPickItem]) {
        self.collection = collection
        self.items = items
        request = PresentationRequest(defaults: collection.defaults)
        scope = Self.scope(for: collection)
    }

    private static func scope(for collection: AppProjects) -> Scope {
        let defaults = collection.defaults
        let recents = defaults.object(forKey: ProjectMenuPreference.recentPrefix + collection.app.id) as? Bool
        return (defaults.bool(forKey: ProjectQuickPickDefaults.nameOnly), collection.canPin,
                defaults.vsCodeRecentProjectLimit, recents, collection.offersNewWindow)
    }

    var nameOnly: Bool { scope.nameOnly }
    var isCurrent: Bool {
        request.isCurrent && collection.defaults.bool(forKey: ProjectQuickPickDefaults.enabled)
            && scope == Self.scope(for: collection)
    }
}

/// The menu already resolved the resource and installation. Keep its action,
/// never use the displayed (possibly duplicate or truncated) strings as keys.
struct ProjectQuickPickItem {
    let name: String
    let parent: String
    let path: String
    let pinned: Bool
    let isFolder: Bool
    let open: @MainActor () -> Void
    var openInNewWindow: (@MainActor () -> Void)?

    init(_ project: ProjectTarget, pinned: Bool, open: @escaping @MainActor () -> Void) {
        name = project.url.lastPathComponent
        parent = project.url.deletingLastPathComponent().path
        path = project.url.path
        self.pinned = pinned
        isFolder = project.isFolder
        self.open = open
    }

    func matches(_ terms: [Substring], nameOnly: Bool) -> Bool {
        let text = nameOnly ? name : path
        return terms.allSatisfy { text.localizedStandardContains($0) }
    }
}

final class ProjectQuickPickPanel: SearchPanel, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private static var current: ProjectQuickPickPanel?
    private var observations = Set<AnyCancellable>()
    private let nameOnly: Bool
    private var items: [ProjectQuickPickItem]
    private var filtered = [ProjectQuickPickItem]()
    private let cells = NSHashTable<ProjectQuickPickCell>.weakObjects()
    let newWindowButton: NSButton?

    static func show(_ snapshot: ProjectQuickPickSnapshot, on screen: NSScreen) {
        current?.clear()
        guard let frame = placement(in: screen.visibleFrame),
              let panel = ProjectQuickPickPanel(frame: frame, snapshot: snapshot) else { return }
        current = panel
        panel.makeKeyAndOrderFront(nil)
        if !panel.makeFirstResponder(panel.query) { panel.clear() }
    }

    convenience init?(frame: NSRect, snapshot: ProjectQuickPickSnapshot) {
        guard snapshot.isCurrent, snapshot.collection.applicationAvailable else { return nil }
        self.init(frame: frame, application: snapshot.collection.app.name, nameOnly: snapshot.nameOnly, items: snapshot.items)
        let center = NotificationCenter.default
        center.publisher(for: UserDefaults.didChangeNotification, object: snapshot.collection.defaults)
            .sink { [weak self] _ in if !snapshot.isCurrent { self?.clear() } }.store(in: &observations)
        center.publisher(for: NSWindow.willCloseNotification, object: self)
            .sink { [weak self] _ in self?.clear() }.store(in: &observations)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.activeSpaceDidChangeNotification)
            .sink { [weak self] _ in self?.clear() }.store(in: &observations)
    }

    init(frame: NSRect, application: String, nameOnly: Bool, items: [ProjectQuickPickItem]) {
        self.nameOnly = nameOnly
        self.items = items
        newWindowButton = items.contains { $0.openInNewWindow != nil }
            ? NSButton(title: ProjectQuickPickDefaults.newWindowButton, target: nil, action: #selector(clickNewWindow)) : nil
        super.init(frame: frame, scope: application, placeholder: nameOnly ? "项目名称" : "名称或路径",
                   results: "固定项和最近项目", hint: "↑↓ 选择    ↩ 打开    esc 取消", actionButton: newWindowButton)
        if let button = newWindowButton {
            button.target = self
            button.controlSize = .small
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
            button.toolTip = ProjectQuickPickDefaults.newWindowHelp
            button.setAccessibilityLabel(ProjectQuickPickDefaults.newWindowAction)
            button.setAccessibilityHelp(ProjectQuickPickDefaults.newWindowHelp)
        }
        scope.lineBreakMode = .byTruncatingMiddle
        scope.toolTip = application
        scope.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        let scopeWidth = max(frame.width * ProjectQuickPickLayout.scopeFraction, newWindowButton?.intrinsicContentSize.width ?? 0)
        scope.widthAnchor.constraint(lessThanOrEqualToConstant: scopeWidth).isActive = true
        query.delegate = self
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(click)
        onDismiss = { [weak self] in self?.clear() }
        filter()
    }

    func controlTextDidChange(_ obj: Notification) { filter() }

    private func filter() {
        let terms = query.stringValue.split(whereSeparator: \.isWhitespace)
        filtered = items.filter { $0.matches(terms, nameOnly: nameOnly) }
        table.reloadData()
        select(0)
        updateNewWindowAction()
        status.stringValue = "\(filtered.count) 项"
        empty.isHidden = !filtered.isEmpty
        empty.stringValue = items.isEmpty ? "此应用没有可用的固定项或最近项目" : "没有匹配的项目"
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        navigate(command, in: textView) { self.choose(self.table.selectedRow) }
    }

    @objc private func click() { choose(table.clickedRow) }

    private var selectedNewWindow: (@MainActor () -> Void)? {
        let row = table.selectedRow
        return filtered.indices.contains(row) ? filtered[row].openInNewWindow : nil
    }

    func tableViewSelectionDidChange(_ notification: Notification) { updateNewWindowAction() }

    private func updateNewWindowAction() {
        guard let button = newWindowButton else { return }
        let available = selectedNewWindow != nil
        button.isHidden = !available
        button.isEnabled = available
        query.setAccessibilityHelp(available ? ProjectQuickPickDefaults.newWindowHelp : nil)
        query.setAccessibilityCustomActions(available ? [
            NSAccessibilityCustomAction(name: ProjectQuickPickDefaults.newWindowAction) { [weak self] in
                self?.openInNewWindow() ?? false
            }
        ] : nil)
    }

    // A command can arrive as a key equivalent or via the nonactivating
    // panel's field editor. Don't take Return away from an input method.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        handleNewWindowKey(event) || super.performKeyEquivalent(with: event)
    }

    override func sendEvent(_ event: NSEvent) {
        if !handleNewWindowKey(event) { super.sendEvent(event) }
    }

    private func handleNewWindowKey(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, Int(event.keyCode) == kVK_Return || Int(event.keyCode) == kVK_ANSI_KeypadEnter,
              event.modifierFlags.intersection([.command, .option, .control, .shift, .function]) == .command,
              let editor = query.currentEditor() as? NSTextView, firstResponder === editor,
              !editor.hasMarkedText(), selectedNewWindow != nil else { return false }
        if !event.isARepeat { _ = openInNewWindow() }
        return true
    }

    @objc private func clickNewWindow() { _ = openInNewWindow() }

    private func openInNewWindow() -> Bool {
        guard let action = selectedNewWindow, (query.currentEditor() as? NSTextView)?.hasMarkedText() != true else {
            return false
        }
        clear()
        action()
        return true
    }

    private func choose(_ index: Int) {
        guard filtered.indices.contains(index) else { return }
        let selection = filtered[index]
        clear()
        selection.open()
    }

    override func clear() {
        if Self.current === self { Self.current = nil }
        observations.removeAll()
        items.removeAll()
        filtered.removeAll()
        updateNewWindowAction()
        cells.allObjects.forEach { $0.clear() }
        scope.toolTip = nil
        status.stringValue = ""
        empty.stringValue = ""
        super.clear()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { filtered.count }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { WindowResultHighlight() }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let cell = ProjectQuickPickCell(filtered[row])
        cells.add(cell)
        return cell
    }
}

final class ProjectQuickPickCell: NSTableCellView {
    let parent = NSTextField(labelWithString: "")

    init(_ item: ProjectQuickPickItem) {
        super.init(frame: .zero)
        let title = NSTextField(labelWithString: item.name)
        title.font = SettingsWindowFont.label
        title.setAccessibilityLabel((item.pinned ? "已固定，" : "") + item.name + "，" + item.parent)
        setAccessibilityLabel(item.path)
        toolTip = item.path
        parent.stringValue = item.parent
        parent.font = .preferredFont(forTextStyle: .callout)
        // The parent is the only distinction between same-name projects.
        // Use type size, not a dimmed color on the popover, for hierarchy.
        parent.textColor = .labelColor
        let symbol = item.pinned ? "pin.fill" : (item.isFolder ? "folder" : "doc")
        let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil)!)
        icon.contentTintColor = item.pinned ? .controlAccentColor : .secondaryLabelColor
        for label in [title, parent] {
            label.lineBreakMode = .byTruncatingMiddle
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        let line = NSStackView(views: [icon, title, parent])
        line.spacing = WindowSearchLayout.inset
        line.translatesAutoresizingMaskIntoConstraints = false
        addSubview(line)
        textField = title
        imageView = icon
        NSLayoutConstraint.activate([
            line.leadingAnchor.constraint(equalTo: leadingAnchor, constant: WindowSearchLayout.inset),
            line.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -WindowSearchLayout.inset),
            line.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: ProjectQuickPickLayout.icon),
            title.widthAnchor.constraint(equalTo: widthAnchor, multiplier: ProjectQuickPickLayout.nameFraction)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func clear() {
        setAccessibilityLabel(nil)
        textField?.stringValue = ""
        textField?.setAccessibilityLabel(nil)
        parent.stringValue = ""
        imageView?.image = nil
        toolTip = nil
    }
}
