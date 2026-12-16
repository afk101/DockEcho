import AppKit
import Combine

/// An icon hovered in the real Dock or in one of its copies.
struct HoverTarget {
    let bundleID: String
    let anchor: NSRect              // screen area the panel sits next to
    let screen: NSScreen            // display of the Dock that was used
    let orientation: DockOrientation
    var hitArea: NSRect? = nil      // copies include the space between drawn icons
    var pinnedItem: DockItem?
    var folderIsCurrent: (() -> Bool)?
    var onPreviewShown: ((NSWindow) -> Void)?

    func sameIcon(as other: HoverTarget?) -> Bool {
        guard let other else { return false }
        return other.bundleID == bundleID && other.pinnedItem?.pin == pinnedItem?.pin
            && ScreenGeometry.displayID(other.screen) == ScreenGeometry.displayID(screen)
    }
}

/// What the pointer is on, in the real Dock or one of its copies.
enum DockHover {
    case app(HoverTarget)   // a running app's icon
    case folder(URL, HoverTarget)  // a pinned file or folder on a copy
    case other              // another icon (not running, Trash...): previews go away
    case away               // no icon: the pointer may be on its way to the previews
}

/// Shows the window thumbnails of the hovered app, above its Dock icon.
final class PreviewController {
    typealias Capture = ([CGWindowID], CGFloat, @escaping (CGWindowID, CGImage) -> Void) -> Task<Void, Never>?
    private let capture: Capture?
    var onThumbnailSuccess: (() -> Void)?
    private let defaults: UserDefaults
    private var choice: ClickWindowChoice?
    private var choiceObservers = Set<AnyCancellable>()
    private var localClick: Any?
    var isChoosing: Bool { choice != nil }
    var canReadChoice = { AXIsProcessTrusted() }
    var resolveChoice = ClickWindowChoice.resolve
    var showChoice: (PreviewPanel, @escaping () -> Void) -> Void = { $0.showChoice(cancel: $1) }
    var focusChoice: (WindowInfo, WindowActions.FocusOrder, @escaping () -> Bool) -> Void = {
        WindowActions.focus($0, order: $1, allowed: $2)
    }
    private let work: PreviewWork
    let privacy: PreviewPrivacy
    let preferences: PreviewPreferences
    weak var windowPins: WindowPinController?
    let windowPairs: WindowPairController
    let windowReturn: WindowReturnController
    let tileUndo: TileUndoController

    var isEnabled: Bool {
        get { preferences.enabled }
        set { preferences.enabled = newValue }
    }

    private let panel = PreviewPanel()
    var holdsShelfOpen: Bool { isChoosing || panel.isVisible }
    private let mouseLocation: () -> NSPoint
    private var switchCandidate: HoverTarget?
    private var motionSample = NSPoint.zero
    private var lastPoint = NSPoint.zero
    private var stationarySince: TimeInterval = 0
    private var target: HoverTarget?
    private var previewApp: NSRunningApplication?
    private var previewMoves = [AXUIElement: SearchWindowMove]()
    private var minimizeRead: Task<Void, Never>?
    private var nextMinimizeCheck: TimeInterval = 0
    private var placement: PreviewPlacement?
    private weak var zoomTarget: PreviewTileView?
    private var zoomPanel: PreviewZoomPanel?
    private var zoomSource: PreviewZoomSource?
    private var tracker: Timer?
    private var outsideSince: Date?
    private var nextSourceCheck: TimeInterval = 0
    private var clickMonitor: Any?

    init(defaults: UserDefaults = .standard, capture: Capture? = nil,
         mouseLocation: @escaping () -> NSPoint = { NSEvent.mouseLocation }) {
        self.capture = capture
        self.defaults = defaults
        privacy = PreviewPrivacy(defaults: defaults)
        work = PreviewWork(privacy: privacy)
        preferences = PreviewPreferences(defaults: defaults)
        windowPairs = WindowPairController(preferences: preferences, privacy: privacy)
        windowReturn = WindowReturnController(defaults: defaults, privacy: privacy)
        tileUndo = TileUndoController(defaults: defaults, privacy: privacy)
        self.mouseLocation = mouseLocation
        work.clearPanel = { [weak self] in self?.clearPanel() }
        windowPairs.onContextChange = { [weak self] in
            self?.tileUndo.reset()
            self?.windowReturn.reset()
            if self?.previewApp != nil { self?.hideNow() }
        }
        preferences.onEnabledChange = { [weak self] enabled in
            self?.tileUndo.reset()
            if enabled { self?.requestPermissionsIfNeeded() } else {
                self?.windowReturn.reset()
                self?.hideNow()
            }
        }
        // A keyboard change in Settings need not move the pointer out of the old panel.
        preferences.onPanelInvalidation = { [weak self] in self?.hideNow() }
        preferences.onHoverInvalidation = { [weak self] in
            if self?.isChoosing == false { self?.hideNow() }
        }
        panel.content.onMinimizeReveal = { [weak self] in self?.nextMinimizeCheck = 0 }
        panel.content.onSelect = { [weak self] info, option in self?.select(info, option: option) }
        panel.content.onCommand = { [weak self] info, command in self?.perform(command, for: info) }
        // A click anywhere else (on the real Dock too) dismisses the previews. Clicks in
        // DockEcho's own windows are not seen here; the copies report them separately.
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) {
            [weak self] event in
            if event.type != .otherMouseDown || self?.isChoosing == true { self?.hideNow() }
        }
    }

    deinit {
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        if let localClick { NSEvent.removeMonitor(localClick) }
        tracker?.invalidate()
        minimizeRead?.cancel()
    }

    func requestPermissionsIfNeeded() {
        if !Permissions.accessibility { Permissions.requestAccessibility() }
        if !privacy.noScreenCapture && !Permissions.screenRecording(in: defaults) {
            Permissions.requestScreenRecording(in: defaults)
        }
    }

    /// Only one presenter can own the pointer. Do not replace a tracking
    /// window menu; the copy may not send a second event for the same slot.
    @MainActor func routeHover(_ hover: DockHover, folders: FolderPreviewController) {
        guard !isChoosing else { return }
        panel.content.afterMenu = nil
        if case .folder(_, let target) = hover, panel.content.isTrackingMenu {
            folders.hideNow()
            panel.content.afterMenu = { [weak self, weak folders] in
                guard let self, let folders, (target.hitArea ?? target.anchor).contains(self.mouseLocation()) else { return }
                self.routeHover(hover, folders: folders)
            }
            return
        }
        self.hover(hover)
        folders.hover(hover)
    }

    func hover(_ hover: DockHover) {
        guard !isChoosing else { return }
        work.cancelShow()
        guard isEnabled, !panel.content.isTrackingMenu else { return }
        let newTarget: HoverTarget
        switch hover {
        case .away:
            switchCandidate = nil
            return                          // the tracker decides when to hide
        case .other, .folder: hideNow(); return
        case .app(let t): newTarget = t
        }
        guard allowsTarget(newTarget) else { hideNow(); return }
        if panel.isVisible {
            if newTarget.sameIcon(as: target) {
                target = newTarget
                switchCandidate = nil
            } else {
                if !newTarget.sameIcon(as: switchCandidate) {
                    stationarySince = ProcessInfo.processInfo.systemUptime
                }
                switchCandidate = newTarget
            }
            return
        }
        work.watchImages(for: newTarget.bundleID)
        let current = work.isCurrent()
        let show = DispatchWorkItem { [weak self] in
            guard current() else { return }
            self?.show(newTarget)
        }
        work.pendingShow = show
        DispatchQueue.main.asyncAfter(deadline: .now() + preferences.delay, execute: show)
    }

    func hideNow() { work.hideNow() }

    private func clearPanel() {
        choice = nil
        choiceObservers.removeAll()
        if let localClick { NSEvent.removeMonitor(localClick); self.localClick = nil }
        clearZoom()
        cancelMinimizeRead()
        tracker?.invalidate()
        tracker = nil
        outsideSince = nil
        target = nil
        previewApp = nil
        previewMoves.removeAll()
        placement = nil
        switchCandidate = nil
        panel.dismiss()
        panel.content.clear()
    }

    // MARK: Showing

    /// Both input paths check the same installation and screen before reading a single title.
    func windowChoice(for item: DockItem, at icon: HoverTarget) -> (ClickWindowChoice, PreviewPlacement)? {
        guard item.kind == .app, item.isRunning, item.id == icon.bundleID,
              allowsTarget(icon), let placement = PreviewPlacement(visible: icon.screen.visibleFrame,
                  anchor: icon.anchor, orientation: icon.orientation) else { return nil }
        let context = WindowSearchContext(policy: privacy.policy(), destination: ScreenGeometry.displayKey(icon.screen),
                                          panel: placement.region)
        guard context.policy.allowsPanel(on: context.destination, bundleID: item.id, frame: context.panel), canReadChoice(),
              let request = resolveChoice(item, context, preferences.scope) else { return nil }
        return (request, placement)
    }

    /// A click bypasses only the hover delay. Its fallback belongs to this read, never to a visible panel.
    func chooseWindow(for item: DockItem, at icon: HoverTarget, fallback: @escaping () -> Void) -> Bool {
        guard defaults.chooseWindowOnClick, let (request, placement) = windowChoice(for: item, at: icon) else { return false }
        hideNow()
        choice = request
        work.watchImages(for: icon.bundleID)
        observeChoice()
        let current = work.isCurrent()
        let finish: @MainActor ([ClickWindowChoice.Row]) -> Void = { [weak self] rows in
            guard let self, current() else { return }
            guard self.permits(request) else { self.hideNow(); return }
            var resolved = request
            resolved.rows = rows
            let groups = resolved.groups(on: icon.screen, sort: self.preferences.sort)
            guard groups.flatMap(\.windows).count > 1 else {
                self.hideNow()
                fallback()
                return
            }
            self.choice = resolved
            let image = request.owner.process?.icon ?? NSWorkspace.shared.icon(forFile: item.url.path)
            self.present(groups, at: icon, placement: placement, name: item.name, image: image, app: nil)
        }
        work.pendingChoice = Task.detached(priority: .userInitiated) {
            let rows = request.read { Task.isCancelled }
            if !Task.isCancelled { await finish(rows) }
        }
        return true
    }

    private func observeChoice() {
        localClick = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]) {
            [weak self] event in
            guard let self, event.window !== self.panel else { return event }
            // The read may still be in flight; the panel cannot receive cancelOperation yet.
            if event.type != .keyDown || event.charactersIgnoringModifiers == "\u{1b}" { self.hideNow() }
            return event
        }
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.activeSpaceDidChangeNotification)
            .sink { [weak self] _ in self?.hideNow() }.store(in: &choiceObservers)
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification, object: defaults)
            .sink { [weak self] _ in
                guard let self, let choice = self.choice else { return }
                if !self.permits(choice) { self.hideNow() }
            }.store(in: &choiceObservers)
    }

    private func permits(_ choice: ClickWindowChoice) -> Bool {
        defaults.chooseWindowOnClick && MouseGesture.click.action(in: defaults) == .activate && permitsWindowChoice(choice)
    }

    func permitsWindowChoice(_ choice: ClickWindowChoice) -> Bool {
        let policy = privacy.policy()
        return isEnabled && preferences.scope == choice.scope && policy.rules == choice.context.policy.rules &&
            policy.displays == choice.context.policy.displays && canReadChoice() &&
            choice.access.current(choice.owner) && ApplicationTarget(choice.item) == choice.installation
    }

    private func show(_ newTarget: HoverTarget) {
        guard allowsTarget(newTarget) else { hideNow(); return }
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: newTarget.bundleID).filter {
            newTarget.pinnedItem?.matchesPin($0.bundleURL, identifier: $0.bundleIdentifier) ?? true
        }
        guard let app = apps.first(where: { $0.activationPolicy == .regular }) ?? apps.first else {
            hideNow()
            return
        }
        let current = work.isCurrent()
        let policy = privacy.policy()
        let local = ScreenGeometry.displayID(newTarget.screen)
        let allowed = WindowList.windows(of: app).filter { policy.allowsSource($0.previewFrame) }
        let displays = preferences.showCrossDisplayActions && preferences.scope == .all ? MoveDisplay.connected() : []
        var moves = [AXUIElement: SearchWindowMove]()
        let groups = PreviewGroup.make(allowed, local: local, sort: preferences.sort, scope: preferences.scope,
                                       minimizedLast: preferences.minimizedLast) { info in
            let frame = info.previewFrame
            let source = PreviewGroup.displayID(for: frame)
            if displays.count > 1, let source, source != local, let frame {
                let bounds = ScreenGeometry.quartz(fromCocoa: frame)
                if let route = SearchWindowMove.previewRoute(for: bounds, to: local, displays: displays),
                   route.source.id == source, route.offersPreviewMove(info, frame: bounds) {
                    moves[info.element] = route
                }
            }
            return source
        }
        guard current() else { return }
        let windows = groups.flatMap(\.windows)
        guard preferences.shouldShow(windowCount: windows.count),
              let placement = PreviewPlacement(visible: newTarget.screen.visibleFrame, anchor: newTarget.anchor,
                                               orientation: newTarget.orientation) else { hideNow(); return }

        let icon = app.icon ?? NSWorkspace.shared.icon(forFile: app.bundleURL?.path ?? "/")
        previewMoves = moves
        present(groups, at: newTarget, placement: placement, name: app.localizedName ?? "", image: icon, app: app)
    }

    private func present(_ groups: [PreviewGroup], at newTarget: HoverTarget, placement: PreviewPlacement,
                         name: String, image: NSImage, app: NSRunningApplication?) {
        work.cancelAll()
        cancelMinimizeRead()
        clearZoom()
        target = newTarget
        previewApp = app
        self.placement = placement
        let id = ScreenGeometry.displayID(newTarget.screen), key = ScreenGeometry.displayKey(newTarget.screen)
        let preparePair = app.flatMap { windowPairs.menu(for: WindowSearchApp.eligible($0),
            on: id, key: key, dismiss: dismissal(for: newTarget)) }
        let size = panel.content.show(appName: name, groups: groups, placeholder: image,
                                      available: placement.region.size,
                                      mode: allowsImages ? preferences.mode : .list, size: preferences.size,
                                      pinMenu: app.flatMap { pinMenu(for: $0, target: newTarget) }, preparePair: preparePair,
                                      tileUndoTicket: { [weak self] info in
                                          self?.tileUndo.ticket(for: info, on: id, key: key)
                                      },
                                      minimizeVisibility: !isChoosing && preferences.minimizeEnabled
                                        ? preferences.minimizeVisibility : nil, choosing: isChoosing,
                                      crossDisplayOriginalFirst: { info in
                                          previewMoves[info.element] == nil ? nil : preferences.originalFirst
                                      })
        panel.setFrame(placement.frame(for: size), display: false)
        let windows = groups.flatMap(\.windows)
        guard validateVisible(windows) else { return }
        if isChoosing {
            showChoice(panel) { [weak self] in self?.hideNow() }
        } else {
            panel.orderFrontRegardless()
        }
        if panel.isVisible {
            newTarget.onPreviewShown?(panel)
            startTracking()
        }

        guard !panel.content.isList else { return }
        let candidates = windows.filter { !$0.isMinimized && $0.windowID != 0 }
        work.pendingCapture = request(candidates, size: CGFloat(preferences.size.rawValue)) { [weak self] id, image in
            self?.panel.content.setThumbnail(image, for: id)
        }
    }

    /// Capture the process that supplied this preview. Never look up another instance by name.
    private func pinMenu(for app: NSRunningApplication, target: HoverTarget) -> PreviewPinMenu? {
        guard preferences.windowPinsEnabled, let windowPins, let owner = WindowSearchApp.eligible(app),
              owner.bundleID == target.bundleID else { return nil }
        return PreviewPinMenu(owner: owner, screen: target.screen, controller: windowPins,
                              dismissPreview: dismissal(for: target))
    }

    private func dismissal(for target: HoverTarget) -> (WindowInfo) -> Bool {
        let current = work.isCurrent()
        return { [weak self] info in
            guard let self, current(), target.sameIcon(as: self.target), self.validateVisible([info]) else { return false }
            self.hideNow()
            return true
        }
    }

    // MARK: Privacy

    private func allowsTarget(_ target: HoverTarget) -> Bool {
        isEnabled && privacy.policy().allowsPanel(on: ScreenGeometry.displayKey(target.screen), bundleID: target.bundleID)
    }

    private var allowsImages: Bool {
        guard let target else { return false }
        return privacy.allowsWindowImages(for: target.bundleID)
    }

    private func validateVisible(_ windows: [WindowInfo]) -> Bool {
        guard isEnabled, let target else { hideNow(); return false }
        let policy = privacy.policy()
        let key = ScreenGeometry.displayKey(target.screen)
        let local = ScreenGeometry.displayID(target.screen)
        func allowed(_ window: WindowInfo) -> Bool {
            // Privacy and scope must check the same position if the window is moving.
            lazy var frame = window.previewFrame
            return policy.allowsSource(frame) && preferences.scope.includes(PreviewGroup.displayID(for: frame), on: local)
        }
        guard policy.allowsPanel(on: key, bundleID: target.bundleID, frame: panel.frame) else { hideNow(); return false }
        if let choice {
            guard permits(choice), choice.current(windows) else { hideNow(); return false }
        } else if !windows.allSatisfy(allowed) {
            hideNow()
            return false
        }
        return true
    }

    /// Check both ends before starting, immediately before each system request and on delivery.
    private func request(_ windows: [WindowInfo], size: CGFloat, zoom: Bool = false,
                         receive: @escaping (CGWindowID, CGImage) -> Void) -> Task<Void, Never>? {
        let current = work.isCurrent(zoom: zoom)
        guard allowsImages, let owner = windows.first?.pid, validateVisible(windows), current() else { return nil }
        let allowed: (CGWindowID) -> Bool = { [weak self] id in
            guard let self, current(), self.allowsImages,
                  let window = windows.first(where: { $0.windowID == id && $0.pid == owner }) else { return false }
            return self.validateVisible([window]) && current()
        }
        let deliver: (CGWindowID, CGImage) -> Void = { [weak self] id, image in
            guard allowed(id) else { return }
            receive(id, image)
            self?.onThumbnailSuccess?()
        }
        let ids = windows.map(\.windowID)
        if let capture { return capture(ids, size, deliver) }
        // Do not use the hover path's first speculative capture to request access on a click.
        if isChoosing && !Permissions.screenRecordingReported { return nil }
        return Thumbnailer.capture(ids, owner: owner, maxPoints: size, zoom: zoom, defaults: defaults,
                                   allowed: allowed, onImage: deliver)
    }

    // MARK: Hiding when the pointer leaves

    private func startTracking() {
        outsideSince = nil
        switchCandidate = nil
        motionSample = mouseLocation()
        lastPoint = motionSample
        guard tracker == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in self?.track() }
        RunLoop.main.add(timer, forMode: .common)
        tracker = timer
    }

    /// Keeps the panel while the pointer is on it, on the icon, or between the two.
    private func track() {
        guard panel.isVisible, let t = target else { hideNow(); return }
        // A source window may move while a stationary panel is open. Avoid AX work
        // on each mouse sample and do not poll at all with screen restrictions off.
        if privacy.rules.checkSources || preferences.scope == .local {
            let now = ProcessInfo.processInfo.systemUptime
            if now >= nextSourceCheck {
                guard validateVisible(panel.content.windows) else { return }
                nextSourceCheck = now + PreviewSwitchConstants.sourceCheckInterval
            }
        }
        // The menu can extend beyond the panel's original tracking region.
        if panel.content.isTrackingMenu {
            cancelZoom()
            outsideSince = nil
            switchCandidate = nil
            return
        }
        let point = mouseLocation()
        if isChoosing { trackZoom(at: point); return }
        if acceptSwitch(at: point, from: t) { return }
        refreshMinimizeButtons()
        trackZoom(at: point)
        let zone = panel.frame.union(t.anchor).insetBy(dx: -6, dy: -6)
        if zone.contains(point) {
            outsideSince = nil
        } else if let since = outsideSince {
            if Date().timeIntervalSince(since) > 0.25 { hideNow() }
        } else {
            outsideSince = Date()
        }
    }

    /// Along the Dock, switch on movement. On the way to the open panel, switch only
    /// if the pointer actually settles on the neighbor instead of continuing into the panel.
    private func acceptSwitch(at point: NSPoint, from current: HoverTarget) -> Bool {
        let previous = motionSample
        let moved = hypot(point.x - previous.x, point.y - previous.y) >= PreviewSwitchConstants.motionSlop
        let now = ProcessInfo.processInfo.systemUptime
        if moved { motionSample = point }
        // Even sub-slop progress is motion, not a dwell; only its direction needs a baseline.
        if point != lastPoint { lastPoint = point; stationarySince = now }
        guard let next = switchCandidate else { return false }
        guard (next.hitArea ?? next.anchor).contains(point), !panel.frame.contains(point) else {
            switchCandidate = nil
            return false
        }
        if ScreenGeometry.displayID(next.screen) == ScreenGeometry.displayID(current.screen) {
            if moved {
                if Self.headsToward(panel.frame, from: previous, through: point) { return false }
            } else if now - stationarySince < PreviewSwitchConstants.settleInterval {
                return false
            }
        }
        work.watchImages(for: next.bundleID)
        show(next)
        return true
    }

    /// Does continued motion enter the panel? Intersect the forward ray's x and y
    /// intervals; the same test works for bottom, left and right Docks and clamped panels.
    static func headsToward(_ panel: NSRect, from previous: NSPoint, through point: NSPoint) -> Bool {
        var enter: CGFloat = 0, leave = CGFloat.infinity
        for (position, delta, low, high) in [(point.x, point.x - previous.x, panel.minX, panel.maxX),
                                             (point.y, point.y - previous.y, panel.minY, panel.maxY)] {
            if delta == 0 {
                if position < low || position > high { return false }
            } else {
                let a = (low - position) / delta, b = (high - position) / delta
                enter = max(enter, min(a, b))
                leave = min(leave, max(a, b))
            }
        }
        return enter <= leave
    }

    // MARK: Hover enlargement

    private func zoomTile(at point: NSPoint) -> PreviewTileView? {
        guard preferences.magnify, allowsImages, panel.isVisible, !panel.content.isTrackingMenu,
              let tile = panel.content.hitTest(panel.convertPoint(fromScreen: point)) as? PreviewTileView,
              !tile.info.isMinimized, tile.info.windowID != 0 else { return nil }
        return tile
    }

    /// Use the existing tracking timer for dwell, so invalidating it also cancels a pending zoom.
    private func trackZoom(at point: NSPoint) {
        guard let tile = zoomTile(at: point) else { cancelZoom(); return }
        let now = ProcessInfo.processInfo.systemUptime
        if tile !== zoomTarget {
            cancelZoom()
            zoomTarget = tile
            work.zoomDeadline = now + PreviewZoomConstants.delay
            return
        }
        work.startZoomIfDue(at: now) {
            if let zoomPanel, let zoomSource { return refresh(tile, in: zoomPanel, from: zoomSource) }
            return enlarge(tile)
        }
    }

    private func enlarge(_ tile: PreviewTileView) -> Task<Void, Never>? {
        request([tile.info], size: PreviewZoomConstants.maxSide, zoom: true) {
            [weak self, weak tile] _, image in
            guard let self, let tile, self.zoomTarget === tile, self.zoomTile(at: self.mouseLocation()) === tile,
                  let region = self.placement?.region else { return }
            let zoom = PreviewZoomPanel()
            self.zoomPanel = zoom
            zoom.present(image, beside: tile, in: region, list: self.panel.content.isList) { frame in
                guard let target = self.target else { return false }
                return self.privacy.policy().allowsPanel(on: ScreenGeometry.displayKey(target.screen),
                                                         bundleID: target.bundleID, frame: frame)
            }
            if zoom.isVisible { self.beginRefresh(of: tile.info) }
        }
    }

    /// No extra AX work on the static path. A speculative first image does not
    /// authorize subsequent captures if either system permission is unconfirmed.
    private func beginRefresh(of info: WindowInfo) {
        guard #available(macOS 14.0, *), preferences.refreshZoom, Permissions.accessibilityReported,
              Permissions.screenRecordingReported, let target,
              let owner = choice?.owner ?? previewApp.flatMap(WindowSearchApp.eligible),
              owner.bundleID == target.bundleID, owner.pid == info.pid,
              let frame = info.previewFrame else { return }
        let context = WindowSearchContext(policy: privacy.policy(), destination: ScreenGeometry.displayKey(target.screen),
                                          panel: panel.frame)
        guard let source = context.source(at: frame),
              preferences.scope == .all || source.id == context.destination else { return }
        let window = MoveTarget(element: info.element, pid: info.pid, windowID: info.windowID)
        zoomSource = PreviewZoomSource(owner: owner, target: window, context: context, sourceDisplay: source.id)
        work.scheduleRefresh(preferences.zoomRefreshRate)
    }

    private func stillExpanded(_ tile: PreviewTileView, in zoom: PreviewZoomPanel, from source: PreviewZoomSource) -> Bool {
        guard isEnabled, preferences.refreshZoom, !defaults.noScreenCapture,
              zoomTarget === tile, zoomPanel === zoom, zoom.isVisible, zoom.isOnActiveSpace, panel.isOnActiveSpace,
              zoom.occlusionState.contains(.visible), panel.occlusionState.contains(.visible),
              zoomTile(at: mouseLocation()) === tile, let target, target.bundleID == source.owner.bundleID,
              tile.info.windowID == source.target.windowID, tile.info.pid == source.target.pid,
              CFEqual(tile.info.element, source.target.element), Permissions.accessibilityReported,
              Permissions.screenRecordingReported else { return false }
        if let choice, !permits(choice) { return false }
        let policy = privacy.policy()
        let key = ScreenGeometry.displayKey(target.screen)
        return key == source.context.destination && policy.rules == source.context.policy.rules &&
            policy.displays == source.context.policy.displays &&
            policy.allowsPanel(on: key, bundleID: target.bundleID, frame: panel.frame) &&
            policy.allowsPanel(on: key, bundleID: target.bundleID, frame: zoom.frame)
    }

    private func refresh(_ tile: PreviewTileView, in zoom: PreviewZoomPanel,
                         from source: PreviewZoomSource) -> Task<Void, Never>? {
        guard #available(macOS 14.0, *) else { return nil }
        let current = work.isCurrent(zoom: true)
        let expanded = { [weak self, weak tile, weak zoom] in
            guard current(), let tile, let zoom else { return false }
            return self?.stillExpanded(tile, in: zoom, from: source) == true
        }
        return Task { @MainActor [weak self, weak zoom] in
            let image = await source.refreshedImage(while: expanded, capture: Thumbnailer.refresh)
            guard current(), !Task.isCancelled, let zoom else { return }
            guard let image, let self else { zoom.clear(); return }
            zoom.replaceImage(image)
            self.work.scheduleRefresh(self.preferences.zoomRefreshRate)
        }
    }

    private func cancelZoom() {
        work.cancelZoom()
        clearZoom()
    }

    private func clearZoom() {
        zoomTarget = nil
        zoomSource = nil
        zoomPanel?.clear()
        zoomPanel = nil
    }

    // MARK: Actions

    /// Brings the window forward on the display of the Dock that was used.
    /// The ordinary click uses the Dock display by default; Option inverts that choice.
    private func select(_ info: WindowInfo, option: Bool) {
        guard let screen = target?.screen else { return }
        windowReturn.reset()
        if let choice {
            guard validateVisible([info]) else { return }
            hideNow()
            let current = work.isCurrent()
            focusChoice(info, .windowFirst) { [weak self] in
                guard let self, current(), self.permits(choice) else { return false }
                return choice.current([info])
            }
            return
        }
        let destination = preferences.useOriginalDisplay(option: option) ? nil : screen
        if destination == nil, windowReturn.enabled, !info.isMinimized {
            let target = MoveTarget(element: info.element, pid: info.pid, windowID: info.windowID)
            guard let app = previewApp, !app.isTerminated, app.processIdentifier == info.pid,
                  validateVisible([info]),
                  target.isListed(in: AX.windows(of: info.pid), currentID: AX.windowID(info.element))
            else { hideNow(); return }
            if let owner = WindowSearchApp.eligible(app),
               windowReturn.select(PairWindow(owner: owner, target: target)) {
                hideNow()
                return
            }
        }
        if let route = previewMoves[info.element] {
            selectCrossDisplay(info, route: route, destination: destination)
            return
        }
        hideNow()
        WindowActions.focus(info, onto: destination, request: MoveUndo.request(for: destination))
    }

    /// Keep the displayed intent tied to the original process, AX member and display pair.
    /// Losing movability must not turn an in-place switch into a move, or retarget a peer.
    private func selectCrossDisplay(_ info: WindowInfo, route: SearchWindowMove, destination: NSScreen?) {
        guard let app = previewApp, !app.isTerminated, app.processIdentifier == info.pid,
              validateVisible([info]) else { hideNow(); return }
        let target = MoveTarget(element: info.element, pid: info.pid, windowID: info.windowID)
        let screen = destination.flatMap { screen -> NSScreen? in
            let displays = MoveDisplay.connected()
            guard ScreenGeometry.displayID(screen) == route.destination.id,
                  route.source.current(in: displays) != nil, route.destination.current(in: displays) != nil,
                  let frame = target.liveFrame(),
                  let live = SearchWindowMove.previewRoute(for: frame, to: route.destination.id, displays: displays),
                  live.source.id == route.source.id, live.offersPreviewMove(info, frame: frame) else { return nil }
            return screen
        }
        hideNow()
        let current = work.isCurrent()
        WindowActions.focus(info, onto: screen, request: MoveUndo.request(for: screen), order: .windowFirst) {
            current() && !app.isTerminated && target.isListed(in: AX.windows(of: info.pid), currentID: AX.windowID(info.element))
        }
    }

    private func perform(_ command: PreviewCommand, for info: WindowInfo) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard let screen = target?.screen else { return }
        switch command {
        case .close: close(info); return
        case .minimize: changeMinimization(info, restore: false); return
        case .restore: changeMinimization(info, restore: true); return
        case .arrange(let layout):
            guard let app = previewApp, !app.isTerminated, app.processIdentifier == info.pid,
                  validateVisible([info]) else { hideNow(); return }
            hideNow()
            tileUndo.arrange(info, owner: WindowSearchApp.eligible(app), on: ScreenGeometry.displayID(screen),
                             key: ScreenGeometry.displayKey(screen), to: layout) {
                // A preview can have an inferred number. The legacy command still
                // targets its exact AX member, never a lookup by that number.
                guard !app.isTerminated, AX.windows(of: info.pid).contains(where: { CFEqual($0, info.element) }) else { return }
                let live = AX.windowID(info.element)
                guard live == 0 || info.windowID == 0 || live == info.windowID else { return }
                WindowActions.arrange(info, to: layout, on: screen)
            }
            return
        case .undoTile(let ticket):
            guard validateVisible([info]) else { return }
            hideNow()
            tileUndo.restore(ticket, for: info, on: ScreenGeometry.displayID(screen), key: ScreenGeometry.displayKey(screen))
            return
        case .move(let id):
            guard let destination = ScreenGeometry.screen(withID: id) else { return }
            WindowActions.focus(info, onto: destination, request: MoveUndo.request(for: destination))
        case .minimizeAll:
            guard let app = NSRunningApplication(processIdentifier: info.pid) else { return }
            let windows = WindowList.windows(of: app)
            guard windows.contains(where: { $0.isSame(as: info) }) else { return }
            if WindowActions.minimizeAll(windows) > 0 { windows.forEach(tileUndo.minimized) }
        }
        hideNow()
    }

    private func cancelMinimizeRead() {
        minimizeRead?.cancel()
        minimizeRead = nil
        nextMinimizeCheck = 0
    }

    /// Only inspect visible buttons, off the pointer path. Share one AX window list per pass.
    private func refreshMinimizeButtons() {
        guard preferences.minimizeEnabled, minimizeRead == nil else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now >= nextMinimizeCheck else { return }
        nextMinimizeCheck = now + PreviewPanelConstants.minimizeCheckInterval
        let tiles = panel.content.visibleMinimizeTiles
        guard !tiles.isEmpty else { return }
        guard let check = minimizeCheck() else { hideNow(); return }
        let windows = tiles.map(\.info)
        let current = work.isCurrent()
        let apply: @MainActor ([Bool?]) -> Void = { [weak self] states in
            guard let self, current() else { return }
            self.minimizeRead = nil
            guard !self.panel.content.isTrackingMenu else { return }
            for (tile, state) in zip(tiles, states) { tile.updateMinimizeState(state) }
        }
        minimizeRead = Task.detached(priority: .userInitiated) {
            guard !Task.isCancelled else { return }
            let members = AX.windows(of: check.app.processIdentifier)
            var states = [Bool?]()
            for info in windows {
                guard !Task.isCancelled else { return }
                states.append(check.state(of: info, among: members))
            }
            if !Task.isCancelled { await apply(states) }
        }
    }

    private func minimizeCheck() -> PreviewMinimizeCheck? {
        guard isEnabled, let target, let app = previewApp, !app.isTerminated,
              app.bundleIdentifier == target.bundleID else { return nil }
        let policy = privacy.policy()
        let destination = ScreenGeometry.displayKey(target.screen)
        guard policy.allowsPanel(on: destination, bundleID: target.bundleID, frame: panel.frame) else { return nil }
        let context = WindowSearchContext(policy: policy, destination: destination, panel: panel.frame)
        return PreviewMinimizeCheck(app: app, context: context)
    }

    /// Keep the intent shown on the button or menu. Never reinterpret a stale press as a toggle.
    private func changeMinimization(_ info: WindowInfo, restore: Bool) {
        guard let check = minimizeCheck(),
              check.state(of: info, among: AX.windows(of: info.pid)) == restore else { hideNow(); return }
        hideNow()
        guard restore else {
            if WindowActions.minimize(info) { tileUndo.minimized(info) }
            return
        }
        tileUndo.minimized(info)

        // The menu may have seen a newer state than the tile. Passing the verified state
        // also tells focus not to raise an already-restored window if the AX write loses a race.
        let current = work.isCurrent()
        WindowActions.focus(info.withMinimized(true)) { [weak self] in
            guard let self, self.isEnabled, current() else { return false }
            let policy = self.privacy.policy()
            return policy.rules == check.context.policy.rules && policy.displays == check.context.policy.displays &&
                check.state(of: info, among: AX.windows(of: info.pid)) != nil
        }
    }

    private func close(_ info: WindowInfo) {
        guard let screen = target?.screen else { return }
        guard WindowActions.close(info) else { NSSound.beep(); return }
        cancelZoom()
        previewMoves.removeValue(forKey: info.element)
        let size = panel.content.remove(info)
        if panel.content.isEmpty {
            hideNow()
        } else if let placement {
            panel.setFrame(placement.frame(for: size), display: true)
        }
        // The app may ask to save first: if the window is still there, bring it forward
        // (on the same display) so its dialog can be seen.
        work.pendingCloseCheck?.cancel()
        let request = MoveUndo.request(for: screen)
        let current = work.isCurrent()
        let check = DispatchWorkItem { [weak self] in
            guard let self, current(), WindowList.contains(info) else { return }
            self.hideNow()
            WindowActions.focus(info, onto: screen, request: request)
        }
        work.pendingCloseCheck = check
        DispatchQueue.main.asyncAfter(deadline: .now() + PreviewSwitchConstants.closeCheckDelay, execute: check)
    }
}

/// Use the original process and exact AX member, not the title, list order or an inferred ID alone.
private struct PreviewMinimizeCheck {
    let app: NSRunningApplication
    let context: WindowSearchContext

    func state(of info: WindowInfo, among windows: [AXUIElement]) -> Bool? {
        let element = info.element
        let target = MoveTarget(element: element, pid: info.pid, windowID: info.windowID)
        guard !app.isTerminated, app.processIdentifier == info.pid,
              target.isListed(in: windows, currentID: AX.windowID(element)),
              let height = context.policy.displays.first?.frame.height,
              let frame = WindowSearchCatalog.windowFrame(element, pid: info.pid, height: height),
              context.source(at: frame) != nil, AX.bool(element, "AXFullScreen") == false,
              AX.isSettable(element, kAXMinimizedAttribute) else { return nil }
        return AX.bool(element, kAXMinimizedAttribute)
    }
}

extension WindowInfo {
    func withMinimized(_ minimized: Bool) -> WindowInfo {
        WindowInfo(element: element, windowID: windowID, pid: pid, title: title, isMinimized: minimized)
    }
}
