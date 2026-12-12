import AppKit
import Combine

@MainActor
final class FolderPreviewController {
    typealias Load = (URL, FolderSort, Bool, Bool, @escaping (Result<FolderListing?, Error>) -> Void) -> Task<Void, Never>
    typealias Render = (FolderLocalFile, Int) -> FolderFilePage?
    private typealias C = FolderPanelMetrics
    let preferences: FolderPreviewPreferences
    private let panel = FolderPreviewPanel()
    private let load: Load
    private let present: @MainActor (FolderPreviewPanel) -> Void
    private let mouseLocation: () -> NSPoint
    private var target: HoverTarget?
    private var folder: URL?
    private var files: [URL: FolderLocalFile]?
    private let render: Render
    private let fileQueue = OperationQueue()
    private var fileRevision = 0
    private var reviewAt: TimeInterval?
    private var pending: DispatchWorkItem?
    private var reading: Task<Void, Never>?
    private let privacy: PreviewPrivacy
    private var invalidation: AnyCancellable?
    private var generation = 0
    private var tracker: Timer?
    private var outsideSince: TimeInterval?

    init(defaults: UserDefaults = .standard, privacy: PreviewPrivacy, load: @escaping Load = FolderListingLoader().load,
         render: @escaping Render = FolderFilePage.render,
         present: @escaping @MainActor (FolderPreviewPanel) -> Void = { $0.orderFrontRegardless() },
         perform: @escaping @MainActor (FolderCommand, URL) -> Bool = { command, url in
             switch command {
             case .open: return NSWorkspace.shared.open(url)
             case .reveal: NSWorkspace.shared.activateFileViewerSelecting([url]); return true
             }
         },
         mouseLocation: @escaping () -> NSPoint = { NSEvent.mouseLocation }) {
        preferences = FolderPreviewPreferences(defaults: defaults)
        self.privacy = privacy
        self.load = load
        self.render = render
        fileQueue.maxConcurrentOperationCount = 1
        fileQueue.qualityOfService = .userInitiated
        self.present = present
        self.mouseLocation = mouseLocation
        invalidation = privacy.invalidated.sink { [weak self] in self?.hideNow() }
        preferences.onChange = { [weak self] in self?.hideNow() }
        panel.content.fileView.onPage = { [weak self] in self?.previewSelection(page: $0) }
        panel.content.fileView.onClose = { [weak self] in self?.closeFile() }
        panel.content.table.onSelectionChange = { [weak self] in self?.previewSelection(page: 1) }
        panel.content.table.onDismiss = { [weak self] in self?.hideNow() }
        panel.content.table.onCommand = { [weak self] command, url in
            guard let self, self.tracker != nil else { return }
            if perform(command, url) { self.hideNow() } else { self.panel.content.table.onUnavailable?() }
        }
    }

    deinit {
        fileQueue.cancelAllOperations()
        pending?.cancel()
        reading?.cancel()
        tracker?.invalidate()
    }

    func hover(_ hover: DockHover) {
        switch hover {
        case .app, .other: hideNow()
        case .away:
            // Before presentation, leaving cancels the read. Afterwards allow travel into the list.
            if tracker == nil { hideNow() }
        case .folder(let url, let next):
            guard preferences.enabled, url.isFileURL, allows(next) else { hideNow(); return }
            if folder == url, next.sameIcon(as: target), next.orientation == target?.orientation {
                target = next
                if tracker != nil { place(count: panel.content.table.numberOfRows) }
                return
            }
            hideNow()
            folder = url
            target = next
            let current = generation
            let delay = DispatchWorkItem { [weak self] in self?.beginReading(url, generation: current) }
            pending = delay
            DispatchQueue.main.asyncAfter(deadline: .now() + preferences.delay, execute: delay)
        }
    }

    func hideNow() {
        guard target != nil else { return }
        generation += 1
        cancelFileWork()
        panel.content.onPreview = nil
        pending?.cancel()
        pending = nil
        reading?.cancel()
        reading = nil
        target = nil
        folder = nil
        files = nil
        outsideSince = nil
        tracker?.invalidate()
        tracker = nil
        panel.orderOut(nil)
        panel.content.clear()
    }

    private func allows(_ target: HoverTarget, frame: NSRect? = nil) -> Bool {
        privacy.policy().allowsPanel(on: ScreenGeometry.displayKey(target.screen), frame: frame)
    }

    private func beginReading(_ url: URL, generation current: Int) {
        guard generation == current, preferences.enabled else { return }
        guard let target, allows(target) else { hideNow(); return }
        pending = nil
        reading = load(url, preferences.sort, preferences.showHidden, preferences.previewFiles) { [weak self] result in
            guard let self, self.generation == current, self.preferences.enabled else { return }
            self.reading = nil
            guard self.allows(target) else { self.hideNow(); return }
            switch result {
            case .success(nil): self.hideNow()  // pinned document or package
            case .success(let listing):
                self.files = listing?.previews
                self.show(url, items: listing?.items)
            case .failure: self.show(url, items: nil)
            }
        }
    }

    private func show(_ url: URL, items: [URL]?) {
        guard let target, (target.hitArea ?? target.anchor).contains(mouseLocation()) else { hideNow(); return }
        guard place(count: items?.count ?? 0) else { return }
        panel.content.show(folder: url, items: items, sort: preferences.sort, previewFiles: preferences.previewFiles)
        if preferences.previewFiles {
            panel.content.onPreview = { [weak self] in self?.toggleFile() }
        }
        panel.content.layoutSubtreeIfNeeded()
        let timer = Timer(timeInterval: C.trackingInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.trackPointer() }
        }
        tracker = timer
        RunLoop.main.add(timer, forMode: .common)
        guard allows(target, frame: panel.frame) else { hideNow(); return }
        present(panel)
    }

    @discardableResult
    private func place(count: Int) -> Bool {
        guard let target, let frame = FolderPreviewPanel.frame(visible: target.screen.visibleFrame,
            anchor: target.anchor, edge: target.orientation, count: count, previewing: panel.content.isPreviewing),
              allows(target, frame: frame) else { hideNow(); return false }
        panel.setFrame(frame, display: false)
        return true
    }

    // The first-responder list owns the selection, including while the file surface is up.
    private var selection: URL? {
        let table = panel.content.table
        guard table.ownsKeyboard, table.items.indices.contains(table.selectedRow) else { return nil }
        return table.items[table.selectedRow]
    }

    private func toggleFile() {
        let view = panel.content
        if view.isPreviewing { closeFile(); return }
        guard preferences.enabled, preferences.previewFiles, tracker != nil, selection != nil else { return }
        view.setPreviewing(true)
        guard place(count: view.table.numberOfRows) else { return }
        view.layoutSubtreeIfNeeded()
        previewSelection(page: 1)
    }

    private func closeFile() {
        let view = panel.content
        guard view.isPreviewing, target != nil else { return }
        cancelFileWork()
        view.setPreviewing(false)
        guard place(count: view.table.numberOfRows) else { return }
        view.layoutSubtreeIfNeeded()
    }

    private func cancelFileWork() {
        fileRevision += 1
        reviewAt = nil
        fileQueue.cancelAllOperations()
    }

    private func previewSelection(page: Int) {
        guard panel.content.isPreviewing else { return }
        cancelFileWork()
        guard let target, allows(target, frame: panel.frame) else { hideNow(); return }
        guard let url = selection else { closeFile(); return }
        guard let file = files?[url] else {
            panel.content.fileView.reset("此项无法预览")
            return
        }
        panel.content.fileView.reset("正在读取…")
        let revision = fileRevision
        // Bound memory when keys repeat. Cancel queued work, and ignore a decoder already running.
        fileQueue.addOperation { [weak self, render] in
            let result = render(file, page)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.acceptsFile(url, revision: revision) else { return }
                guard let result else {
                    self.panel.content.fileView.reset("无法读取此文件")
                    return
                }
                self.panel.content.fileView.show(result, name: url.lastPathComponent, page: page)
                self.reviewAt = ProcessInfo.processInfo.systemUptime + FolderFileLayout.refreshInterval
            }
        }
    }

    private func acceptsFile(_ url: URL, revision: Int) -> Bool {
        guard fileRevision == revision, panel.content.isPreviewing else { return false }
        guard let target, preferences.enabled, preferences.previewFiles, allows(target, frame: panel.frame)
        else { hideNow(); return false }
        guard selection == url else { closeFile(); return false }
        return true
    }

    /// Detect moves, replacements and evictions while a page is on screen, without rereading its contents.
    private func reviewVisibleFile() {
        guard let reviewAt, ProcessInfo.processInfo.systemUptime >= reviewAt else { return }
        self.reviewAt = nil
        guard let url = selection, let file = files?[url] else { closeFile(); return }
        let revision = fileRevision
        fileQueue.addOperation { [weak self] in
            let valid = file.isCurrent
            DispatchQueue.main.async { [weak self] in
                guard let self, self.acceptsFile(url, revision: revision) else { return }
                if valid { self.reviewAt = ProcessInfo.processInfo.systemUptime + FolderFileLayout.refreshInterval }
                else { self.panel.content.fileView.reset("文件已更改或移走") }
            }
        }
    }

    private func trackPointer() {
        guard let target, !panel.content.table.isDraggingFile else { return }
        if panel.content.isPreviewing {
            guard panel.content.table.ownsKeyboard else { closeFile(); return }
            reviewVisibleFile()
        }
        let point = mouseLocation()
        let region = panel.frame.union(target.anchor).insetBy(dx: -C.margin, dy: -C.margin)
        if region.contains(point) || target.hitArea?.contains(point) == true {
            outsideSince = nil
        } else if let since = outsideSince {
            if ProcessInfo.processInfo.systemUptime - since >= C.dismissDelay { hideNow() }
        } else {
            outsideSince = ProcessInfo.processInfo.systemUptime
        }
    }
}
