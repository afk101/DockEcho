import AppKit
import SwiftUI
import Combine

/// References owned by the application. Switching pages must not start a second
/// Dock, permission monitor, folder reader or shortcut registrar.
@MainActor
struct DockEchoSettings {
    let controller: DockController
    let previews: PreviewPreferences
    let privacy: PreviewPrivacy
    let folders: FolderPreviewPreferences
    var permissions: PermissionStatus
    let system: SystemSettingsGroups
    let setMoveEnabled: (Bool) -> Void
}

/// DockEcho's preferences, separate from the real Dock's System Settings pane.
@MainActor
final class DockEchoSettingsWindow: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, NSWindowDelegate {
    private let window = SettingsSearchWindow(contentRect: NSRect(origin: .zero, size: SettingsWindowLayout.size),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                  backing: .buffered, defer: true)
    private let detail = NSView()
    private let categories = NSTableView()
    private let search = SettingsSidebarSearch()
    private weak var highlight: NSView?
    private var recordingObservation: AnyCancellable?
    private var transferObservation: AnyCancellable?
    private let chooseSettingsFile: SettingsTransfer.Choose?
    private var transfer: SettingsTransfer?
    private var presentationObservation: AnyCancellable?
    var connectedDisplays: () -> [DisplayChoice] = DisplayChoice.connected
    private var displayModel: DisplaySettingsModel?
    private var openingCopy: DisplaySettingsModel.Target?
    private var displayObservation: AnyCancellable?
    private let limit = NSPopUpButton(frame: .zero, pullsDown: false)
    private let custom = NSTextField(string: "")
    private let feedback = NSTextField(labelWithString: SettingsWindowText.customHelp)

    private var showingError = false
    private let settings: DockEchoSettings
    private var defaults: UserDefaults { settings.controller.defaults }

    init(settings: DockEchoSettings, chooseSettingsFile: SettingsTransfer.Choose? = nil) {
        self.chooseSettingsFile = chooseSettingsFile
        self.settings = settings
        super.init()
        window.title = SettingsWindowText.title
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.minSize = SettingsWindowLayout.minimumSize
        window.isReleasedWhenClosed = false
        // Replacing the hosted page changes which controls Tab can reach.
        window.autorecalculatesKeyViewLoop = true
        window.delegate = self
        window.search = search
        search.choose = { [weak self] in self?.reveal($0) }
        search.begin = { [weak self] in self?.highlight?.removeFromSuperview() }
        search.protected = settings.privacy.presentationProtected
        recordingObservation = settings.system.shortcuts.$recording.sink { [weak self] action in
            self?.search.recording = action != nil
        }
        configurePicker()
        configureCustomInput()
        let content = NSView()
        let sidebar = makeSidebar()
        let divider = NSBox()
        divider.boxType = .separator
        // Pin the panes to the window, not to the current SwiftUI page's fitting size.
        for pane in [sidebar, divider, detail] {
            pane.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(pane)
            pane.topAnchor.constraint(equalTo: content.topAnchor).isActive = true
            pane.bottomAnchor.constraint(equalTo: content.bottomAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            sidebar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            divider.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            // A vertical NSBox separator needs an explicit width; its height follows the panes.
            divider.widthAnchor.constraint(equalToConstant: SettingsWindowLayout.dividerWidth),
            detail.leadingAnchor.constraint(equalTo: divider.trailingAnchor),
            detail.trailingAnchor.constraint(equalTo: content.trailingAnchor)
        ])
        window.contentView = content
        window.setContentSize(SettingsWindowLayout.size)
        window.center()
        presentationObservation = settings.privacy.presentationChanged.sink { [weak self] protected in
            self?.presentationChanged(protected)
        }
    }

    func show(copyDisplay key: String? = nil) {
        if let key, !selectCopyDisplay(key) { NSSound.beep(); return }
        if !window.isVisible {
            refreshControls()
            if categories.selectedRow == SettingsCategory.allCases.firstIndex(of: .general) { settings.permissions.refresh() }
            if key == nil, categories.selectedRow == SettingsCategory.allCases.firstIndex(of: .displays) { showDetail(.displays) }
            settings.system.login.refresh()
            settings.system.shortcuts.refreshAvailability()
        }
        window.animationBehavior = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? .none : .default
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        // 首次显示时 AppKit 会重设焦点。仅一块屏时选屏菜单不可用，定位到下一行编辑范围。
        if key != nil {
            let focus = displayModel?.displays.count == 1 ? ShelfEditor.scopeKey : "screen"
            if let item = SettingsSearchIndex.item(focus) { reveal(item) }
        }
    }

    func showCopyStatus() {
        show()
        // 演示中沿用整页遮挡，不构造选屏页。不要打断录制、导入或提交正在编辑的字段。
        if settings.privacy.presentationProtected { select(.displays); return }
        guard !(window.firstResponder is NSTextView) || (window.firstResponder as? NSTextView)?.delegate is NSSearchField,
              let item = SettingsSearchIndex.item(CopyStatus.searchKey) else { return }
        search.clear(resetScope: false)
        reveal(item)
    }

    private func makeSidebar() -> NSView {
        let pane = NSVisualEffectView()
        pane.material = .sidebar
        pane.blendingMode = .behindWindow

        let logo = NSImageView(image: Logo.image(size: SettingsWindowLayout.logoSize))
        let brand = NSTextField(labelWithString: SettingsWindowText.title)
        brand.font = SettingsWindowFont.title
        let heading = NSStackView(views: [logo, brand])
        heading.spacing = SettingsWindowLayout.iconGap
        heading.translatesAutoresizingMaskIntoConstraints = false
        pane.addSubview(heading)

        let table = categories
        table.headerView = nil
        // Use the regular inset highlight: source-list vibrancy obscures
        // the selected label when the window is drawn without a backdrop.
        table.style = .inset
        table.selectionHighlightStyle = .regular
        table.rowHeight = SettingsWindowLayout.categoryHeight
        table.backgroundColor = .clear
        table.allowsEmptySelection = false
        table.setAccessibilityLabel(SettingsWindowText.navigation)
        table.addTableColumn(NSTableColumn(identifier: .init("category")))
        table.dataSource = self
        table.delegate = self
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = table

        scroll.translatesAutoresizingMaskIntoConstraints = false
        pane.addSubview(scroll)
        search.install(in: pane, below: heading, scroll: scroll, categories: table)
        NSLayoutConstraint.activate([
            pane.widthAnchor.constraint(equalToConstant: SettingsWindowLayout.sidebarWidth),
            heading.leadingAnchor.constraint(equalTo: pane.leadingAnchor, constant: SettingsWindowLayout.rowInset),
            heading.topAnchor.constraint(equalTo: pane.topAnchor, constant: SettingsWindowLayout.sidebarTopInset),
            scroll.leadingAnchor.constraint(equalTo: pane.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: pane.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: pane.bottomAnchor)
        ])
        window.initialFirstResponder = table
        table.reloadData()
        select(settings.privacy.presentationProtected ? .privacy : .general)
        return pane
    }

    private func select(_ category: SettingsCategory) {
        guard let row = SettingsCategory.allCases.firstIndex(of: category) else { return }
        if categories.selectedRow == row { showDetail(category) }
        else { categories.selectRowIndexes([row], byExtendingSelection: false) }
        categories.scrollRowToVisible(row)
    }

    private func presentationChanged(_ protected: Bool) {
        search.protected = protected
        if protected {
            // Detach even a scrolled or miniaturized page. No overlay above a live field editor.
            detail.isHidden = true
            transfer?.reset()
            window.dismissPrivateSheets()
            custom.abortEditing()
            window.makeFirstResponder(categories)
            window.undoManager?.removeAllActions()
            select(.privacy)
            detail.isHidden = false
        } else if SettingsCategory.allCases.indices.contains(categories.selectedRow) {
            let current = SettingsCategory.allCases[categories.selectedRow]
            // Do not reveal a path, display or launcher merely because protection ended.
            // Rebuild General with fresh transfer controls, never its previous preview.
            if current.containsPrivateNames || current == .general { select(.general) }
        }
    }

    private var canRevealSetting: Bool {
        !settings.privacy.presentationProtected && settings.system.shortcuts.recording == nil &&
            transfer?.preview == nil && transfer?.busy != true && window.attachedSheet == nil
    }

    /// 先核验，再激活窗口。切页、移走焦点或刷新数量输入框都可能提交或丢弃草稿。
    func selectCopyDisplay(_ key: String) -> Bool {
        guard canRevealSetting, NSApp.modalWindow == nil, !defaults.presentationProtected,
              custom.currentEditor() == nil, displayModel?.candidate == nil,
              !NSColorPanel.sharedColorPanelExists || !NSColorPanel.shared.isVisible else { return false }
        if let editor = window.firstResponder as? NSTextView,
           !(editor.delegate is NSSearchField) || editor.hasMarkedText() { return false }

        let online = connectedDisplays()
        let matches = online.filter { $0.id == key }
        guard UUID(uuidString: key) != nil, matches.count == 1, let source = matches.first else { return false }

        search.clear(resetScope: false)
        if let displayModel, categories.selectedRow == SettingsCategory.allCases.firstIndex(of: .displays) {
            displayModel.refresh(online)
            displayModel.select(source)
        } else {
            // 页面构造时会再次枚举屏幕。若来源刚断开，保留只读目标，不回退到第一块屏。
            openingCopy = .init(display: source, canReconnect: true)
            defer { openingCopy = nil }
            select(.displays)
        }
        // 仅切换编辑范围，保留“跟随全局”。不要替用户启用自定或应用预设。
        displayModel?.editsDisplayShelf = true
        return displayModel?.selected?.id == key
    }

    private func reveal(_ item: SettingsSearchItem) {
        guard canRevealSetting else { return }
        highlight?.removeFromSuperview()
        guard item.category != nil else { search.focus(); return }
        var target = item
        while let page = target.category {
            if SettingsCategory.allCases.firstIndex(of: page) != categories.selectedRow { select(page) }
            // 逐屏项先要有可编辑的屏幕，优先于工具集、重叠隐藏等各自的前置条件。
            if page == .displays, let model = displayModel {
                target = displaySearchTarget(target, model: model)
            }
            if target.key == FolderTrayAction.setting.key, settings.folders.enabled, !defaults.fileTrayEnabled,
               let tray = SettingsSearchIndex.item("tray") {
                target = tray
            }
            window.contentView?.layoutSubtreeIfNeeded()
            let location = SettingsSearchLocation(target, in: detail)
            if location?.enabled != true, let key = target.parent, let parent = SettingsSearchIndex.item(key) {
                target = parent
                continue
            }
            guard let location else { search.explain("当前无法显示“\(item.title)”。"); return }
            let message = explanation(for: item, at: target, enabled: location.enabled)
            search.explain(message)
            // 先滚到预览下方第一行，再定位上方菜单。窄窗也能同时看见菜单和整张示例。
            let prefix = target.section == ShelfEditor.display ? ShelfEditor.displayPrefix : ""
            if target.key == prefix + ShelfPreset.searchKey,
               let theme = SettingsSearchIndex.item(prefix + "theme"),
               let row = SettingsSearchLocation(theme, in: detail)?.row {
                row.scrollToVisible(row.bounds)
            }
            highlight = location.reveal()
            if target.key == CopyStatus.searchKey, let picker = SettingsSearchIndex.item("screen"),
               let row = SettingsSearchLocation(picker, in: detail)?.row {
                row.scrollToVisible(row.bounds)
            }
            search.announce(message.isEmpty ? item.label : message, in: window)
            return
        }
    }

    /// 搜索只指向前置控件，不切换屏幕、编辑范围或继承模式。
    private func displaySearchTarget(_ item: SettingsSearchItem, model: DisplaySettingsModel) -> SettingsSearchItem {
        if item.key == CopyStatus.searchKey { return item }
        if item.needsAutohide, let prerequisite = model.delayPrerequisite(settings.controller) {
            return SettingsSearchIndex.item(prerequisite.key) ?? item
        }
        let local = item.section == ShelfEditor.display
        let needsStableID = local || item.key == DisplayPreferenceConstants.fullScreenKey
        if let screen = SettingsSearchIndex.item("screen"),
           (model.selected == nil && item.section == screen.section) || (needsStableID && !model.canCustomize) {
            return screen
        }
        if (local && !model.editsDisplayShelf) || (item.section == ShelfEditor.global && model.editsDisplayShelf) {
            return SettingsSearchIndex.item(ShelfEditor.scopeKey) ?? item
        }
        if local, !model.customShelf.wrappedValue, item.key != ShelfEditor.displayPrefix + "appearance-preview" {
            return SettingsSearchIndex.item(ShelfEditor.modeKey) ?? item
        }
        return item
    }

    private func explanation(for item: SettingsSearchItem, at target: SettingsSearchItem, enabled: Bool) -> String {
        if item.needsAutohide, let prerequisite = displayModel?.delayPrerequisite(settings.controller) {
            return prerequisite.hint
        }
        if target.key == "screen" {
            if let hint = displayModel?.selectionHint { return hint }
            if item.key == DisplayPreferenceConstants.fullScreenKey { return DisplayPreferenceConstants.fullScreenTemporary }
            if item.section == ShelfEditor.display { return ShelfEditor.temporary }
        }
        if target.key == ShelfEditor.scopeKey, target.key != item.key { return "请在编辑范围中选择“\(item.section)”。" }
        if target.key == ShelfEditor.modeKey, target.key != item.key { return "要单独调整，请先选择“本屏自定”。" }
        let prefix = item.section == ShelfEditor.display ? ShelfEditor.displayPrefix : ""
        if target.key == prefix + DockShelfMaterial.searchKey {
            guard enabled else { return DockShelfMaterial.reducedHint }
            return item.key == prefix + "opacity" ? "要调整不透明度，请将底板材质切回“半透明”。" : ""
        }
        guard enabled else { return "“\(target.title)”当前不可用。" }
        guard target.key != item.key else { return "" }
        switch target.key {
        case prefix + ShelfTintDefaults.searchKey:
            return item.key == prefix + ShelfTintDefaults.colorKey ? "请在“底板着色”中选择“自选颜色”。"
                : "请先选择“系统强调色”或“自选颜色”。"
        case DockMagnification.searchKey: return "要调整放大倍数，请先在“悬停放大”中选择“自定”。"
        case NotificationBadgeMode.searchKey: return "请先在“\(target.title)”中选择“\(NotificationBadgeMode.dot.label)”。"
        case "overlap": return "要调整自动隐藏，请先关闭“窗口重叠时隐藏”。"
        case "layout": return "要调整缩略图大小，请先切换到自动或缩略图布局。"
        case "global-pins": return "请先选择或新建工具集。"
        case "pin-apps":
            return item.key == PinSetDefaults.repairKey ? "当前工具集没有失效应用，无需重新选择。"
                : "请先添加至少两个可用的固定应用。"
        case "shelf-add": return "请先添加文件夹，再为它选择显示范围。"
        case "new-group": return "请先在项目启动组中选择或新建组。"
        case "privacy-lists": return "名单尚未展开。请先点“查看应用和显示器限制”。"
        default: return "要使用“\(item.title)”，请先开启“\(target.title)”。"
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { SettingsCategory.allCases.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let category = SettingsCategory.allCases[row]
        let cell = NSTableCellView()
        let icon = NSHostingView(rootView:
            Image(systemName: category.icon.symbol)
                .font(.system(size: SettingsWindowLayout.symbolSize, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: SettingsWindowLayout.iconSize, height: SettingsWindowLayout.iconSize)
                .background(Color(nsColor: category.icon.tint),
                            in: RoundedRectangle(cornerRadius: SettingsWindowLayout.iconRadius, style: .continuous))
                .accessibilityHidden(true)
        )
        let title = NSTextField(labelWithString: category.rawValue)
        title.font = SettingsWindowFont.supporting
        let row = NSStackView(views: [icon, title])
        row.spacing = SettingsWindowLayout.iconGap
        row.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(row)
        cell.textField = title
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: cell.leadingAnchor),
            row.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor),
            row.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard let table = notification.object as? NSTableView,
              SettingsCategory.allCases.indices.contains(table.selectedRow) else { return }
        if custom.currentEditor() != nil { window.makeFirstResponder(table) }
        showDetail(SettingsCategory.allCases[table.selectedRow])
    }

    private func showDetail(_ category: SettingsCategory) {
        highlight?.removeFromSuperview()
        search.explain()
        displayObservation = nil
        displayModel?.endEditing()
        settings.system.shortcuts.cancelRecording()
        // A rejected draft must still explain the retained value when the user comes back.
        if category == .projects && !settings.privacy.presentationProtected { refreshControls(error: showingError) }
        transferObservation = nil
        transfer?.reset()
        search.transferring = false
        transfer = category == .general && !settings.privacy.presentationProtected
            ? SettingsTransfer(settings: settings, window: window, choose: chooseSettingsFile) : nil
        if let transfer {
            transferObservation = transfer.$busy.combineLatest(transfer.$preview).sink { [weak self] busy, preview in
                guard let self else { return }
                self.search.transferring = busy || preview != nil
                // Retire a focused import/export button before SwiftUI disables it.
                if busy, self.window.firstResponder is NSButton { self.window.makeFirstResponder(self.categories) }
            }
        }
        let pageContent = page(for: category)
        let scroll = ScrollView {
            pageContent
                .environment(\.settingsSearchPage, category)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, SettingsWindowLayout.margin)
                .padding(.bottom, SettingsWindowLayout.margin)
        }
        let host = NSHostingView(rootView:
            VStack(alignment: .leading, spacing: SettingsWindowLayout.sectionGap) {
                Text(category.rawValue)
                    .font(.title.bold())
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, SettingsWindowLayout.margin)
                    .padding(.top, SettingsWindowLayout.pageTopInset)
                if let transfer {
                    TransferDetail(transfer: transfer, general: scroll)
                } else {
                    scroll
                }
            }
            .background(Color(nsColor: .windowBackgroundColor)
                .overlay(Color(nsColor: .separatorColor).opacity(SettingsWindowLayout.paneTintOpacity)))
            .ignoresSafeArea(.container, edges: .top)
            .defaultAppStorage(defaults)
        )
        detail.subviews.forEach { $0.removeFromSuperview() }
        host.translatesAutoresizingMaskIntoConstraints = false
        detail.addSubview(host)
        NSLayoutConstraint.activate([
            host.topAnchor.constraint(equalTo: detail.topAnchor),
            host.leadingAnchor.constraint(equalTo: detail.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: detail.trailingAnchor),
            host.bottomAnchor.constraint(equalTo: detail.bottomAnchor)
        ])
    }

    @ViewBuilder
    private func page(for category: SettingsCategory) -> some View {
        if settings.privacy.presentationProtected && category.containsPrivateNames {
            SettingsGroup {
                SettingsRow("演示保护已开启", detail: "为隐藏名称和路径，暂不显示此页。原设置已保留。") {
                    SettingsButton(title: "预览隐私…") { [weak self] in self?.select(.privacy) }.fixedSize()
                }
            }
        } else {
            settingsPage(for: category)
        }
    }

    @ViewBuilder
    private func settingsPage(for category: SettingsCategory) -> some View {
        switch category {
        case .general:
            VStack(spacing: SettingsWindowLayout.sectionGap) {
                GeneralSettingsPage(settings: settings)
                if let transfer { TransferActions(transfer: transfer) }
            }
        case .projects:
            VStack(alignment: .leading, spacing: SettingsWindowLayout.iconGap) {
                SettingsGroup(SettingsWindowText.projectsGroup) {
                    SettingsRow(SettingsWindowText.field, detail: SettingsWindowText.hint) {
                        ProjectControl(view: limit).frame(width: SettingsWindowLayout.minimumPickerWidth)
                    }
                    Divider()
                    SettingsRow(SettingsWindowText.custom) {
                        ProjectControl(view: custom).frame(width: SettingsWindowLayout.minimumPickerWidth)
                    }
                    ProjectControl(view: feedback).padding(.bottom, SettingsWindowLayout.rowSpacing)
                }
                Text(SettingsWindowText.projectsHelp)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                ProjectMenuSettingsPage()
                    .padding(.top, SettingsWindowLayout.iconGap)
                LaunchGroupSettings(store: settings.controller.panels.launchGroups)
                    .padding(.top, SettingsWindowLayout.iconGap)
            }
        case .applications:
            VStack(alignment: .leading, spacing: SettingsWindowLayout.sectionGap) {
                AppShortcutSettingsPage()
                MenuSearchSettingsGroup()
            }
        case .previews:
            PreviewSettingsPage(preferences: settings.previews)
        case .privacy:
            PreviewPrivacySettingsPage(privacy: settings.privacy)
        case .displays:
            displayPage()
        case .files:
            VStack(alignment: .leading, spacing: SettingsWindowLayout.sectionGap) {
                FileTraySettings()
                TrayCopySettings(defaults: defaults)
                FolderPreviewSettingsPage(preferences: settings.folders, pinSets: settings.controller.panels.pinSets)
            }
        case .mouse:
            MouseSettingsPage()
        case .system:
            settings.system
        case .tools:
            ToolSettingsPage(defaults: defaults)
        }
    }

    private func displayPage() -> DisplaySettingsPage {
        // 换页后重新读取偏好，只继承本次打开设置时选过的屏幕。
        let model = DisplaySettingsModel(defaults: defaults, displays: connectedDisplays(),
                                         target: openingCopy ?? displayModel?.target)
        displayModel = model
        // 换屏、切换范围或完成自定后，前一次搜索的前置提示不再适用。
        let offline = model.$selected.map { $0 == nil }.removeDuplicates().dropFirst()
        let shelfChanged = model.$shelfEditID.dropFirst().map { _ in false }
        displayObservation = offline.merge(with: shelfChanged).sink { [weak self] offline in
            guard let self else { return }
            self.search.explain()
            self.highlight?.removeFromSuperview()
            if offline, !self.settings.privacy.presentationProtected {
                NSAccessibility.post(element: self.window, notification: .announcementRequested,
                                     userInfo: [.announcement: DisplayPreferenceConstants.disconnected,
                                                .priority: NSAccessibilityPriorityLevel.medium.rawValue])
            }
        }
        return DisplaySettingsPage(controller: settings.controller, model: model, displays: connectedDisplays)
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
        custom.identifier = .init(SettingsSearchStyle.customLimitID)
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
        guard !defaults.presentationProtected else { return }
        let text = custom.stringValue
        guard text.allSatisfy({ $0.isASCII && $0.isNumber }), let value = Int(text),
              VSCodeRecentProjectLimit.allowed.contains(value) else {
            refreshControls(error: true)
            return
        }
        if defaults.vsCodeRecentProjectLimit != value { defaults.vsCodeRecentProjectLimit = value }
        refreshControls()
    }

    func windowDidResignKey(_ notification: Notification) { search.cancelFeedback() }

    func windowWillClose(_ notification: Notification) {
        search.clear()
        highlight?.removeFromSuperview()
        displayObservation = nil
        displayModel?.endEditing()
        displayModel = nil
        if categories.selectedRow == SettingsCategory.allCases.firstIndex(of: .displays) {
            detail.subviews.forEach { $0.removeFromSuperview() }
        }
        transfer?.reset()
        settings.system.shortcuts.cancelRecording()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        // End an active field edit before hiding the reusable window.
        let wasEditing = custom.currentEditor() != nil
        sender.makeFirstResponder(nil)
        return !wasEditing || !showingError
    }
}

private extension SettingsCategory {
    var containsPrivateNames: Bool { self == .projects || self == .tools || self == .displays || self == .files }
}

/// Keep the editable AppKit field and its commit-on-focus-loss behavior across page changes.
private struct ProjectControl<Control: NSView>: NSViewRepresentable {
    let view: Control
    func makeNSView(context: Context) -> Control { view }
    func updateNSView(_ nsView: Control, context: Context) {}
}
