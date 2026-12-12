import AppKit
import Combine

@MainActor
final class FolderPreviewController {
    typealias Load = (URL, FolderSort, Bool, Bool, @escaping (Result<FolderListing?, Error>) -> Void) -> Task<Void, Never>
    private typealias C = FolderPanelMetrics
    let preferences: FolderPreviewPreferences
    private let panel = FolderPreviewPanel()
    private let load: Load
    private let present: @MainActor (FolderPreviewPanel) -> Void
    private let mouseLocation: () -> NSPoint
    private var target: HoverTarget?
    private var folder: URL?
    private var files: [URL: FolderLocalFile]?
    private var pending: DispatchWorkItem?
    private var reading: Task<Void, Never>?
    private let privacy: PreviewPrivacy
    private var invalidation: AnyCancellable?
    private var generation = 0
    private var tracker: Timer?
    private var outsideSince: TimeInterval?

    init(defaults: UserDefaults = .standard, privacy: PreviewPrivacy, load: @escaping Load = FolderListingLoader().load,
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
        self.present = present
        self.mouseLocation = mouseLocation
        invalidation = privacy.invalidated.sink { [weak self] in self?.hideNow() }
        preferences.onChange = { [weak self] in self?.hideNow() }
        panel.content.table.onDismiss = { [weak self] in self?.hideNow() }
        panel.content.table.onCommand = { [weak self] command, url in
            guard let self, self.tracker != nil else { return }
            if perform(command, url) { self.hideNow() } else { self.panel.content.table.onUnavailable?() }
        }
    }

    deinit {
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
        panel.content.show(folder: url, items: items, sort: preferences.sort)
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
            anchor: target.anchor, edge: target.orientation, count: count),
              allows(target, frame: frame) else { hideNow(); return false }
        panel.setFrame(frame, display: false)
        return true
    }

    private func trackPointer() {
        guard let target, !panel.content.table.isDraggingFile else { return }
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
