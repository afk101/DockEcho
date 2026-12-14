import AppKit
import Carbon.HIToolbox

/// 暂存列表保留自己的选区和滚动位置；预览只移动独立的游标。
final class TrayPreviewView: NSView {
    private typealias C = FolderPanelMetrics
    let fileView = FolderFileView()
    let origin: NSPoint
    var back: (() -> Void)?
    private let tray: FileTrayView
    private let selectionOnly: Bool
    private let reader: TrayPreviewReader
    private let folder = NSTextField(labelWithString: "")
    private let position = NSTextField(labelWithString: "")
    private let previous = FolderButton(symbol: "chevron.up", label: "上一个文件（↑）")
    private let next = FolderButton(symbol: "chevron.down", label: "下一个文件（↓）")
    private var items: [FileTrayItem]
    private var index: Int
    private var reading: Task<Void, Never>?
    private var observing: Task<Void, Never>?

    var allowed: Bool {
        !isHidden && window?.contentView === self && tray.defaults.canPreviewFromTray &&
            tray.defaults.trayPreviewSelectionOnly == selectionOnly
    }

    init?(tray: FileTrayView, reader: TrayPreviewReader) {
        let rows = tray.table.selectedRowIndexes
        let selected = tray.table.selectedRow
        guard let last = rows.last, last < tray.store.items.count, rows.contains(selected) else { return nil }
        self.tray = tray
        selectionOnly = tray.defaults.trayPreviewSelectionOnly
        let limited = selectionOnly && rows.count > 1
        items = limited ? rows.map { tray.store.items[$0] } : tray.store.items
        index = limited ? rows.count(in: 0..<selected) : selected
        origin = tray.table.visibleRect.origin
        self.reader = reader
        super.init(frame: tray.bounds)
        fileView.onClose = { [weak self] in self?.back?() }
        folder.lineBreakMode = .byTruncatingHead
        folder.textColor = .secondaryLabelColor
        folder.font = .preferredFont(forTextStyle: .caption1)
        position.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        position.alignment = .center
        for button in [previous, next] {
            button.target = self
            button.action = #selector(switchItem(_:))
            button.refusesFirstResponder = true
        }
        [fileView, folder, position, previous, next].forEach { addSubview($0) }
        setAccessibilityHelp("上下键切换文件，左右键翻页，空格或 Esc 返回暂存列表")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    deinit { reading?.cancel(); observing?.cancel() }

    override func layout() {
        super.layout()
        let bottom = C.button + C.padding
        fileView.frame = NSRect(x: 0, y: bottom, width: bounds.width, height: max(0, bounds.height - bottom))
        next.frame = NSRect(x: bounds.width - C.padding - C.button, y: C.padding, width: C.button, height: C.button)
        let width = ceil(position.intrinsicContentSize.width) + C.padding
        position.frame = NSRect(x: next.frame.minX - width, y: next.frame.midY - C.caption / 2,
                                width: width, height: C.caption)
        previous.frame = next.frame.offsetBy(dx: -C.button - width, dy: 0)
        folder.frame = NSRect(x: C.padding, y: position.frame.minY,
                              width: max(0, previous.frame.minX - 2 * C.padding), height: C.caption)
    }

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        guard allowed, event.window === window else { return }
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if event.keyCode == kVK_ANSI_Equal && flags == [.shift] { fileView.zoom(inward: true); return }
        guard flags.isEmpty else { super.keyDown(with: event); return }
        switch Int(event.keyCode) {
        case kVK_Space, kVK_Escape:
            if !event.isARepeat && !event.modifierFlags.contains(.function) { back?() }
        case kVK_UpArrow, kVK_DownArrow: move(by: event.keyCode == kVK_UpArrow ? -1 : 1)
        case kVK_LeftArrow, kVK_RightArrow: fileView.turnPage(by: event.keyCode == kVK_LeftArrow ? -1 : 1)
        case kVK_ANSI_Minus, kVK_ANSI_Equal: fileView.zoom(inward: event.keyCode == kVK_ANSI_Equal)
        default: super.keyDown(with: event)
        }
    }

    @objc private func switchItem(_ sender: NSButton) { move(by: sender === previous ? -1 : 1) }

    private func move(by delta: Int) {
        guard allowed, items.indices.contains(index + delta) else { return }
        index += delta
        showItem()
    }

    func showItem() {
        guard allowed else { return }
        stop()
        let item = items[index]
        folder.stringValue = tray.folderLabel(for: item.url)
        folder.toolTip = item.url.deletingLastPathComponent().path
        let scope = items.count == tray.store.items.count ? "暂存" : "所选"
        position.stringValue = "\(scope) \(index + 1) / \(items.count)"
        previous.isEnabled = index > 0
        next.isEnabled = index + 1 < items.count
        needsLayout = true
        guard FolderFileLimits.extensions.contains(item.url.pathExtension.lowercased()) else {
            status("仅支持本地图片和 PDF")
            return
        }
        read(page: 1)
    }

    private func read(page: Int, snapshot: FolderLocalFile? = nil) {
        guard allowed else { return }
        let item = items[index]
        reading?.cancel()
        status("正在读取…")
        reading = Task { [weak self, reader] in
            let file: FolderLocalFile
            if let snapshot {
                file = snapshot
            } else {
                let source = await reader.file(for: item)
                guard !Task.isCancelled, let self, self.allowed else { return }
                guard let source else { self.status("文件不可用，请检查原件后重新拖入"); return }
                file = source
                self.observe(file)
                self.fileView.onPage = { [weak self] in self?.read(page: $0, snapshot: file) }
            }
            let result = await reader.page(of: file, number: page)
            guard !Task.isCancelled, let self, self.allowed else { return }
            guard let result else {
                self.stop()
                self.status("无法读取，请检查文件或访问权限")
                return
            }
            self.fileView.show(result, name: file.url.lastPathComponent, page: page)
            self.fileView.title.toolTip = file.url.path
        }
    }

    private func status(_ message: String) {
        fileView.reset(message)
        let url = items[index].url
        fileView.title.stringValue = url.lastPathComponent
        fileView.title.toolTip = url.path
    }

    /// 解码中也独立检查身份；文件被移走、替换或回收时不等解码结束。
    private func observe(_ file: FolderLocalFile) {
        observing = Task.detached(priority: .utility) { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: TrayPreviewDefaults.refreshNanoseconds) }
                catch { return }
                if !file.isCurrent { await self?.invalidateFile(); return }
            }
        }
    }

    private func invalidateFile() {
        guard !Task.isCancelled, allowed else { return }
        stop()
        status("文件已更改或移走，请重新拖入")
    }

    private func stop() {
        reading?.cancel()
        reading = nil
        observing?.cancel()
        observing = nil
        fileView.onPage = nil
    }

    func retire() {
        stop()
        isHidden = true
        back = nil
        fileView.onClose = nil
        fileView.reset()
        folder.stringValue = ""
        folder.toolTip = nil
        position.stringValue = ""
        items.removeAll()
    }
}
