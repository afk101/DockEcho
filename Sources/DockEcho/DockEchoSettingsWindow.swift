import AppKit

/// DockEcho's preferences, separate from the real Dock's System Settings pane.
@MainActor
final class DockEchoSettingsWindow: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, NSWindowDelegate {
    private let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable],
                                  backing: .buffered, defer: true)
    private let limit = NSPopUpButton(frame: .zero, pullsDown: false)

    private let custom = NSTextField(string: "")
    private let feedback = NSTextField(labelWithString: SettingsWindowText.customHelp)

    private var showingError = false
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        super.init()
        window.title = SettingsWindowText.title
        window.isReleasedWhenClosed = false
        window.delegate = self
        configurePicker()
        configureCustomInput()
        let divider = NSBox()
        divider.boxType = .separator
        // A vertical NSBox separator needs an explicit width; its height follows the panes.
        divider.widthAnchor.constraint(equalToConstant: 1).isActive = true
        let content = NSStackView(views: [makeSidebar(), divider, makeDetail()])
        content.orientation = .horizontal
        content.alignment = .height
        content.spacing = 0
        window.contentView = content
        window.setContentSize(content.fittingSize)
        window.initialFirstResponder = limit
        window.center()
    }

    func show() {
        if !window.isVisible { refreshControls() }
        window.animationBehavior = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? .none : .default
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func makeSidebar() -> NSView {
        let pane = NSVisualEffectView()
        pane.material = .sidebar
        pane.blendingMode = .withinWindow

        let table = NSTableView()
        table.headerView = nil
        table.style = .sourceList
        table.rowHeight = SettingsWindowLayout.categoryHeight
        table.backgroundColor = .clear
        table.allowsEmptySelection = false
        table.setAccessibilityLabel("设置分类")
        table.addTableColumn(NSTableColumn(identifier: .init("category")))
        table.dataSource = self
        table.delegate = self
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.documentView = table

        scroll.translatesAutoresizingMaskIntoConstraints = false
        pane.addSubview(scroll)
        NSLayoutConstraint.activate([
            pane.widthAnchor.constraint(equalToConstant: SettingsWindowLayout.sidebarWidth),
            scroll.topAnchor.constraint(equalTo: pane.topAnchor, constant: SettingsWindowLayout.sidebarTopInset),
            scroll.leadingAnchor.constraint(equalTo: pane.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: pane.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: pane.bottomAnchor)
        ])
        table.reloadData()
        table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        return pane
    }

    func numberOfRows(in tableView: NSTableView) -> Int { 1 }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = NSTableCellView()
        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: "clock.arrow.circlepath", accessibilityDescription: nil)
        let title = NSTextField(labelWithString: SettingsWindowText.category)
        title.font = SettingsWindowFont.label
        let row = NSStackView(views: [icon, title])
        row.spacing = SettingsWindowLayout.iconGap
        row.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(row)
        cell.imageView = icon
        cell.textField = title
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: SettingsWindowLayout.iconSize),
            row.leadingAnchor.constraint(equalTo: cell.leadingAnchor),
            row.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor),
            row.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }

    private func configurePicker() {
        for value in VSCodeRecentProjectLimit.presets {
            limit.addItem(withTitle: value == 0 ? "0 项（关闭）" : "\(value) 项")
            limit.lastItem?.tag = value
        }
        limit.menu?.addItem(.separator())
        limit.addItem(withTitle: "自定义…")
        limit.lastItem?.tag = VSCodeRecentProjectLimit.customTag
        limit.target = self
        limit.action = #selector(changeLimit)
        limit.setAccessibilityLabel(SettingsWindowText.field)
        limit.setAccessibilityHelp(SettingsWindowText.hint)
        limit.font = SettingsWindowFont.value
        limit.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        limit.widthAnchor.constraint(greaterThanOrEqualToConstant: SettingsWindowLayout.minimumPickerWidth).isActive = true
    }

    @objc private func changeLimit() {
        let choice = limit.selectedTag()
        if choice == VSCodeRecentProjectLimit.customTag {
            custom.selectText(nil)
        } else {
            custom.abortEditing()
            defaults.vsCodeRecentProjectLimit = choice
            refreshControls()
        }
    }

    private func configureCustomInput() {
        custom.delegate = self
        custom.font = SettingsWindowFont.value
        custom.setAccessibilityLabel(SettingsWindowText.custom)
        custom.setAccessibilityHelp(SettingsWindowText.customHelp)
        custom.placeholderString = SettingsWindowText.range
        feedback.font = SettingsWindowFont.supporting
        feedback.textColor = .secondaryLabelColor
    }

    private func refreshControls(error: Bool = false) {
        showingError = error
        let value = defaults.vsCodeRecentProjectLimit
        let tag = VSCodeRecentProjectLimit.presets.contains(value) ? value : VSCodeRecentProjectLimit.customTag
        limit.selectItem(withTag: tag)
        custom.stringValue = String(value)
        feedback.stringValue = error
            ? "请输入 \(SettingsWindowText.range) 的整数，仍使用 \(value) 项。"
            : SettingsWindowText.customHelp
        feedback.textColor = error ? .systemRed : .secondaryLabelColor
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        let text = custom.stringValue
        guard text.allSatisfy({ $0.isASCII && $0.isNumber }), let value = Int(text),
              VSCodeRecentProjectLimit.allowed.contains(value) else {
            refreshControls(error: true)
            return
        }
        if defaults.vsCodeRecentProjectLimit != value { defaults.vsCodeRecentProjectLimit = value }
        refreshControls()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        // End an active field edit before hiding the reusable window.
        let wasEditing = custom.currentEditor() != nil
        sender.makeFirstResponder(nil)
        return !wasEditing || !showingError
    }

    private func supportingText(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = SettingsWindowFont.supporting
        label.textColor = .secondaryLabelColor
        return label
    }

    private func makeDetail() -> NSStackView {
        let title = NSTextField(labelWithString: SettingsWindowText.category)
        title.font = SettingsWindowFont.title
        let context = supportingText("设置正式版 VS Code 右键菜单中的项目数量。")

        let group = makeLimitGroup()
        let detail = NSStackView(views: [title, context, group, feedback])
        detail.orientation = .vertical
        detail.alignment = .leading
        detail.spacing = SettingsWindowLayout.labelGap
        detail.setCustomSpacing(SettingsWindowLayout.sectionGap, after: context)
        detail.setCustomSpacing(SettingsWindowLayout.iconGap, after: group)
        let m = SettingsWindowLayout.margin
        detail.edgeInsets = NSEdgeInsets(top: m, left: m, bottom: m, right: m)
        group.widthAnchor.constraint(equalTo: detail.widthAnchor, constant: -2 * m).isActive = true
        return detail
    }

    private func makeLimitGroup() -> NSBox {
        let label = NSTextField(labelWithString: SettingsWindowText.field)
        label.font = SettingsWindowFont.label
        let hint = supportingText(SettingsWindowText.hint)
        let labels = NSStackView(views: [label, hint])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = SettingsWindowLayout.labelGap

        let box = NSBox()
        box.titlePosition = .noTitle
        box.contentViewMargins = .zero
        let customLabel = NSTextField(labelWithString: SettingsWindowText.custom)
        customLabel.font = SettingsWindowFont.label
        let row = NSGridView(views: [[labels, limit], [customLabel, custom]])
        row.columnSpacing = SettingsWindowLayout.controlGap
        row.rowSpacing = SettingsWindowLayout.iconGap
        row.column(at: 0).xPlacement = .leading
        row.column(at: 1).xPlacement = .fill
        row.yPlacement = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        let inside = box.contentView!
        inside.addSubview(row)
        let inset = SettingsWindowLayout.rowInset
        NSLayoutConstraint.activate([
            box.widthAnchor.constraint(greaterThanOrEqualToConstant: SettingsWindowLayout.minimumGroupWidth),
            row.leadingAnchor.constraint(equalTo: inside.leadingAnchor, constant: inset),
            row.trailingAnchor.constraint(equalTo: inside.trailingAnchor, constant: -inset),
            row.topAnchor.constraint(equalTo: inside.topAnchor, constant: inset),
            row.bottomAnchor.constraint(equalTo: inside.bottomAnchor, constant: -inset)
        ])
        return box
    }
}
