import AppKit

/// Direct drops must work with both the file tray and its destination catalog switched off.
final class ShelfCopyPanel: NSPanel {
    private let page: TrayCopyView
    private let batch: TrayCopyBatch
    var dismissed: (() -> Void)?

    init(drop: ShelfCopyDrop, defaults: UserDefaults, isCurrent: @escaping () -> Bool) {
        let work = TrayCopyBatch(defaults: defaults, drop: drop)
        batch = work
        page = TrayCopyView(sources: drop.sources, defaults: defaults, batch: work)
        super.init(contentRect: page.frame, styleMask: [.titled, .closable, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        title = ShelfFolderDefaults.copyPanelTitle
        isRestorable = false
        isReleasedWhenClosed = false
        isMovable = false
        isFloatingPanel = true
        hidesOnDeactivate = false
        animationBehavior = .none
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        contentView = page
        let height = FileTrayConstants.minimumSize.height + CGFloat(max(0, drop.sources.count - 1)) * TrayCopyDefaults.statusHeight
        setContentSize(NSSize(width: FileTrayConstants.initialSize.width, height: min(height, FileTrayConstants.initialSize.height)))
        initialFirstResponder = page.table
        autorecalculatesKeyViewLoop = true
        page.acceptsDrop = isCurrent
        page.back = { [weak self] in self?.close() }
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(check), name: UserDefaults.didChangeNotification, object: defaults)
        center.addObserver(self, selector: #selector(close), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        center.addObserver(self, selector: #selector(retire), name: NSWindow.willCloseNotification, object: self)
    }

    func present(on screen: NSScreen) {
        let area = screen.visibleFrame
        let size = FileTrayConstants.minimumSize
        let minimum = frameRect(forContentRect: NSRect(origin: .zero, size: size)).size
        guard area.width >= minimum.width, area.height >= minimum.height,
              batch.permitted, page.acceptsDrop?() == true else { close(); return }
        let width = min(frame.width, area.width)
        let height = min(frame.height, area.height)
        setFrame(NSRect(x: floor(area.midX - width / 2), y: floor(area.midY - height / 2),
                        width: width, height: height), display: false)
        makeKeyAndOrderFront(nil)
        guard isVisible, self.screen == screen else { close(); return }
        makeFirstResponder(page.table)
    }

    @objc private func check() {
        if !batch.permitted || page.acceptsDrop?() != true { close() }
    }

    override func cancelOperation(_ sender: Any?) { page.cancelOrBack() }

    override func orderOut(_ sender: Any?) {
        retire()
        super.orderOut(sender)
    }

    @objc private func retire() {
        guard !page.isHidden else { return }
        NotificationCenter.default.removeObserver(self)
        page.retire()
        dismissed?()
        dismissed = nil
    }
}
