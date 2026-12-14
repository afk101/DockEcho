import AppKit
import Combine

@MainActor
final class FolderPreviewController {
    typealias Load = (URL, FolderSort, Bool, Bool, @escaping (Result<FolderListing?, Error>) -> Void) -> Task<Void, Never>
    typealias ReadLevel = (FolderLocation, FolderSort, Bool, Bool) throws -> FolderListing?
    typealias Render = (FolderLocalFile, Int) -> FolderFilePage?
    typealias CheckTrayItem = (FolderLevel, URL) -> FileTrayItem?
    private typealias C = FolderPanelMetrics
    let preferences: FolderPreviewPreferences
    private let panel = FolderPreviewPanel()
    var holdsShelfOpen: Bool { panel.isVisible }
    private let load: Load
    private let readLevel: ReadLevel
    private struct ReturnPoint {
        let location: FolderLocation
        let selection: FolderEntry
        let origin: NSPoint
        let query: String
    }
    private var parents: [ReturnPoint] = []
    private var listRows = 0
    private var inspectAt: TimeInterval?
    private let present: @MainActor (FolderPreviewPanel) -> Void
    private let mouseLocation: () -> NSPoint
    private var target: HoverTarget?
    private var folder: URL?
    private var files: [URL: FolderLocalFile]?
    private let render: Render
    private let trayStore: FileTrayStore?
    private let checkTrayItem: CheckTrayItem
    private let fileQueue = OperationQueue()
    private var fileRevision = 0
    private var reviewAt: TimeInterval?
    private var pending: DispatchWorkItem?
    private var reading: Task<Void, Never>?
    private let privacy: PreviewPrivacy
    private var invalidation: AnyCancellable?
    private var shelfChange: AnyCancellable?
    private var trayChange: AnyCancellable?
    private var shelf: ShelfFolder? { target?.pinnedItem?.shelf }
    private var canAddToTray: Bool {
        trayStore != nil && preferences.enabled && preferences.showTrayButton && preferences.defaults.folderTrayAvailable
    }
    private var requiresVerifiedLevel: Bool {
        preferences.filterCurrentLevel || preferences.browseSubfolders || shelf != nil || canAddToTray
    }
    private var generation = 0
    private var tracker: Timer?
    private var outsideSince: TimeInterval?

    init(defaults: UserDefaults = .standard, privacy: PreviewPrivacy, trayStore: FileTrayStore? = nil,
         checkTrayItem: @escaping CheckTrayItem = { $0.verifiedTrayItem($1) },
         load: @escaping Load = FolderListingLoader().load,
         readLevel: @escaping ReadLevel = { try $0.read(sortedBy: $1, showHidden: $2, previewFiles: $3) },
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
        self.readLevel = readLevel
        self.render = render
        self.trayStore = trayStore
        self.checkTrayItem = checkTrayItem
        fileQueue.maxConcurrentOperationCount = 1
        fileQueue.qualityOfService = .userInitiated
        self.present = present
        self.mouseLocation = mouseLocation
        invalidation = privacy.invalidated.sink { [weak self] in self?.hideNow() }
        shelfChange = NotificationCenter.default.publisher(for: ShelfFolderDefaults.changed, object: defaults)
            .sink { [weak self] _ in
                // The host retires changed strips. A scope edit on another copy need not close this list.
                guard let self, self.target?.folderIsCurrent?() != true else { return }
                self.hideNow()
            }
        // A quick off/on must retire both the previous buttons and any checks already in flight.
        trayChange = NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification, object: defaults)
            .map { _ in defaults.folderTrayAvailable }.prepend(defaults.folderTrayAvailable)
            .removeDuplicates().dropFirst().sink { [weak self] _ in self?.hideNow() }
        preferences.onChange = { [weak self] in self?.hideNow() }
        panel.content.fileView.onPage = { [weak self] in self?.previewSelection(page: $0) }
        panel.content.fileView.onClose = { [weak self] in self?.closeFile() }
        panel.content.table.onSelectionChange = { [weak self] in self?.previewSelection(page: 1) }
        panel.content.table.onNavigate = { [weak self] in self?.navigate($0) }
        panel.content.table.onDismiss = { [weak self] in self?.hideNow() }
        panel.content.table.onAddToTray = { [weak self] in self?.addToTray($0) }
        panel.content.table.canStartDrag = { [weak self] in self?.allowsCommand($0) == true }
        panel.content.table.onCommand = { [weak self] command, url in
            guard let self, self.allowsCommand(url) else { return }
            if perform(command, url) { self.hideNow() } else { self.panel.content.showUnavailable() }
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
            if folder == url, next.pinnedItem?.shelf == shelf,
               next.sameIcon(as: target), next.orientation == target?.orientation {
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
        parents.removeAll()
        listRows = 0
        inspectAt = nil
        files = nil
        outsideSince = nil
        tracker?.invalidate()
        tracker = nil
        panel.orderOut(nil)
        panel.content.clear()
    }

    private func allows(_ target: HoverTarget, frame: NSRect? = nil) -> Bool {
        guard privacy.policy().allowsPanel(on: ScreenGeometry.displayKey(target.screen), frame: frame) else { return false }
        if let check = target.folderIsCurrent { return check() }
        guard let shelf = target.pinnedItem?.shelf else { return true }
        return shelf.scope == .all && shelf.selected(in: preferences.defaults)
    }

    private func allowsCommand(_ url: URL) -> Bool {
        guard tracker != nil, panel.content.table.items.contains(url) else { return false }
        guard let target, allows(target, frame: panel.frame), shelf?.isCurrent != false else {
            hideNow()
            return false
        }
        return true
    }

    private func beginReading(_ url: URL, generation current: Int) {
        guard generation == current, preferences.enabled else { return }
        guard let target, allows(target) else { hideNow(); return }
        pending = nil
        if requiresVerifiedLevel {
            // A custom root must never enter the legacy path-only listing cache.
            request(FolderLocation(root: url, shelf: shelf, forTray: canAddToTray), restoring: nil)
            return
        }
        reading = load(url, preferences.sort, preferences.showHidden, preferences.previewFiles) { [weak self] result in
            guard let self, self.generation == current, self.preferences.enabled else { return }
            self.reading = nil
            guard self.allows(target) else { self.hideNow(); return }
            switch result {
            case .success(nil): self.hideNow()  // pinned document or package
            case .success(let listing):
                self.show(url, listing: listing)
            case .failure: self.show(url, listing: nil)
            }
        }
    }

    private func navigate(_ step: FolderStep) {
        let table = panel.content.table
        guard tracker != nil, preferences.enabled, preferences.browseSubfolders,
              !panel.content.isPreviewing, !table.isDraggingFile else { return }
        guard let target, allows(target, frame: panel.frame) else { hideNow(); return }
        let destination: FolderLocation
        let restore: ReturnPoint?
        switch step {
        case .child(let url):
            guard table.items.contains(url), let level = table.level,
                  let entry = level.entry(url), let child = level.child(url) else { return }
            parents.append(ReturnPoint(location: level.location, selection: entry, origin: table.visibleRect.origin,
                                       query: panel.content.query))
            destination = child
            restore = nil
        case .parent, .root:
            guard !parents.isEmpty else { return }
            let index = step == .root ? 0 : parents.count - 1
            let point = parents[index]
            parents.removeSubrange(index...)
            destination = point.location
            restore = point
        }
        generation += 1
        reading?.cancel()
        cancelFileWork()
        inspectAt = nil
        // Back is available immediately. Never leave a preceding row or command live while reading.
        display(destination.url, listing: nil, loading: true)
        request(destination, restoring: restore)
    }

    private func request(_ location: FolderLocation, restoring point: ReturnPoint?) {
        let current = generation, sort = preferences.sort, hidden = preferences.showHidden, preview = preferences.previewFiles
        reading = Task.detached(priority: .userInitiated) { [weak self, readLevel] in
            let result = Result { () throws -> FolderListing? in
                try Task.checkCancellation()
                let listing = try readLevel(location, sort, hidden, preview)
                try Task.checkCancellation()
                // A slow provider may return a previously valid snapshot after a rename.
                guard let actual = listing?.level?.location, location.accepts(actual) else { return nil }
                return listing
            }
            guard !Task.isCancelled else { return }
            await self?.receive(result, for: location, revision: current, restoring: point)
        }
    }

    private func receive(_ result: Result<FolderListing?, Error>, for location: FolderLocation,
                         revision: Int, restoring point: ReturnPoint?) {
        guard generation == revision, preferences.enabled, requiresVerifiedLevel else { return }
        reading = nil
        guard let target, allows(target), shelf?.isCurrent != false else { hideNow(); return }
        let listing: FolderListing?
        switch result {
        case .success(nil): hideNow(); return
        case .success(let value): listing = value
        case .failure: listing = nil
        }
        if tracker == nil {
            show(location.url, listing: listing)
            return
        }
        guard isInside(target) else { hideNow(); return }
        guard place(count: listing?.items.count ?? 0) else { return }
        display(location.url, listing: listing)
        let table = panel.content.table
        if let point {
            panel.content.restore(point.selection, origin: point.origin, query: point.query)
        } else if table.ownsKeyboard {
            table.selectVisibleRow()
        }
    }

    private func display(_ url: URL, listing: FolderListing?, loading: Bool = false) {
        files = listing?.previews
        // 单层筛选也用核验过的条目处理打开、定位、拖动，但不额外允许进入目录。
        var level = listing?.level
        level?.allowsNavigation = preferences.browseSubfolders
        panel.content.table.trayStore = canAddToTray && level != nil ? trayStore : nil
        panel.content.show(folder: url, items: listing?.items, sort: preferences.sort,
                           previewFiles: preferences.previewFiles, level: level,
                           parents: parents.map { $0.location.url }, loading: loading,
                           filterScope: preferences.filterCurrentLevel ? preferences.filterScope : nil)
        panel.content.layoutSubtreeIfNeeded()
        if !loading && requiresVerifiedLevel {
            inspectAt = ProcessInfo.processInfo.systemUptime + FolderFileLayout.refreshInterval
        }
    }

    private func addToTray(_ url: URL) {
        let table = panel.content.table
        guard let level = table.level, level.trayEntry(url) != nil, acceptsTrayAction else { return }
        let revision = table.listRevision, file = fileRevision
        // Queue separate clicks in order, without reusing the open/reveal action that closes the panel.
        fileQueue.addOperation { [weak self, checkTrayItem] in
            let item = checkTrayItem(level, url)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.fileRevision == file, self.panel.content.table.listRevision == revision,
                      self.acceptsTrayAction, let store = self.trayStore else { return }
                guard let item, level.stillLists(item, at: url) else {
                    self.panel.content.showTrayStatus("加入失败", file: url)
                    return
                }
                let alreadyAdded = store.items.contains(item)
                store.addVerified([item])
                guard self.panel.content.table.listRevision == revision, self.acceptsTrayAction else { return }
                self.panel.content.showTrayStatus(alreadyAdded ? "已暂存" : "已加入暂存", file: url)
            }
        }
    }

    private var acceptsTrayAction: Bool {
        guard tracker != nil, let target, canAddToTray, !panel.content.isPreviewing,
              !panel.content.table.isDraggingFile else { return false }
        return allows(target, frame: panel.frame)
    }

    private func show(_ url: URL, listing: FolderListing?) {
        guard let target, (target.hitArea ?? target.anchor).contains(mouseLocation()) else { hideNow(); return }
        guard place(count: listing?.items.count ?? 0) else { return }
        display(url, listing: listing)
        if preferences.previewFiles {
            panel.content.onPreview = { [weak self] in self?.toggleFile() }
        }
        let timer = Timer(timeInterval: C.trackingInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.trackPointer() }
        }
        tracker = timer
        RunLoop.main.add(timer, forMode: .common)
        guard allows(target, frame: panel.frame) else { hideNow(); return }
        present(panel)
        if panel.isVisible { target.onPreviewShown?(panel) }
    }

    @discardableResult
    private func place(count: Int) -> Bool {
        // A small child must not shrink out from under the pointer that just entered it.
        listRows = preferences.browseSubfolders || preferences.filterCurrentLevel ? max(listRows, count) : count
        guard let target, let frame = FolderPreviewPanel.frame(visible: target.screen.visibleFrame,
            anchor: target.anchor, edge: target.orientation, count: listRows, previewing: panel.content.isPreviewing,
            filtering: preferences.filterCurrentLevel),
              allows(target, frame: frame) else { hideNow(); return false }
        panel.setFrame(frame, display: false)
        if panel.isVisible { target.onPreviewShown?(panel) }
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
        let revision = fileRevision, location = panel.content.table.level?.location
        let filtering = preferences.filterCurrentLevel
        // Bound memory when keys repeat. Cancel queued work, and ignore a decoder already running.
        fileQueue.addOperation { [weak self, render] in
            let result = location?.isCurrent == false ? nil : render(file, page)
            let valid = location?.isCurrent != false && (!filtering || file.isCurrent)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.acceptsFile(url, revision: revision) else { return }
                guard valid else { self.hideNow(); return }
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
        guard let target, preferences.enabled, preferences.previewFiles, allows(target, frame: panel.frame),
              shelf?.isCurrent != false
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
                else if self.preferences.filterCurrentLevel { self.hideNow() }
                else { self.panel.content.fileView.reset("文件已更改或移走") }
            }
        }
    }

    // Check only the current path, never enumerate it again in the background. Share the
    // listing cancellation slot so a stale check cannot dismiss a subsequent level.
    private func inspectLocation() {
        guard reading == nil, let inspectAt, ProcessInfo.processInfo.systemUptime >= inspectAt,
              let location = panel.content.table.level?.location ?? parents.last?.location else { return }
        self.inspectAt = nil
        let revision = generation
        reading = Task.detached(priority: .utility) { [weak self] in
            let valid = location.isCurrent
            await self?.finishInspection(valid, revision: revision)
        }
    }

    private func finishInspection(_ valid: Bool, revision: Int) {
        guard generation == revision else { return }
        reading = nil
        guard valid else { hideNow(); return }
        inspectAt = ProcessInfo.processInfo.systemUptime + FolderFileLayout.refreshInterval
    }

    private func isInside(_ target: HoverTarget) -> Bool {
        let point = mouseLocation()
        let region = panel.frame.union(target.anchor).insetBy(dx: -C.margin, dy: -C.margin)
        return region.contains(point) || target.hitArea?.contains(point) == true
    }

    private func trackPointer() {
        guard let target, !panel.content.table.isDraggingFile else { return }
        if panel.content.isPreviewing {
            guard panel.content.table.ownsKeyboard else { closeFile(); return }
            reviewVisibleFile()
        }
        inspectLocation()
        if isInside(target) {
            outsideSince = nil
        } else if let since = outsideSince {
            if ProcessInfo.processInfo.systemUptime - since >= C.dismissDelay { hideNow() }
        } else {
            outsideSince = ProcessInfo.processInfo.systemUptime
        }
    }
}
