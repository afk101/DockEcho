import AppKit
import Combine

/// One lazy set per host. Recreating a copy must not discard its tray or open a second tool window.
@MainActor
final class DockPanels {
    let defaults: UserDefaults
    weak var windowPins: WindowPinController?
    weak var menuSearch: MenuSearchController?
    var showCopySettings: ((String) -> Void)?
    var browser: CopyBrowser?
    var organizer: PinOrganizer?
    var dragWindows: DragWindowController?
    lazy var trayStore = defaults === UserDefaults.standard ? FileTray.sharedStore : FileTrayStore()
    lazy var fileTray = defaults === UserDefaults.standard ? FileTray.shared
        : FileTray(store: trayStore, defaults: defaults)
    lazy var tools = defaults === UserDefaults.standard ? ToolPanel.shared : ToolPanel(defaults: defaults)
    lazy var pinSets = PinSetStore(defaults: defaults)
    lazy var pinSetMenu = PinSetMenu(store: pinSets)
    lazy var launchGroups = LaunchGroupStore(defaults: defaults)
    lazy var launchPanel = LaunchGroupPanel(store: launchGroups)

    init(defaults: UserDefaults) { self.defaults = defaults }

    /// A deleted target is not “last selected”, even if the replacement has the same name.
    func selectDockGroup() -> Bool {
        guard defaults.launchGroupDockAvailable else { return false }
        guard let raw = defaults.object(forKey: LaunchGroupDock.targetKey) else { return true }
        guard let key = raw as? String else { return false }
        if key.isEmpty || launchGroups.unreadable { return true } // The panel explains a damaged catalog.
        guard let group = launchGroups.groups.first(where: { $0.id.uuidString == key }) else { return false }
        if launchGroups.selected?.id != group.id { launchGroups.select(group.id) }
        return launchGroups.selected?.id == group.id
    }
}

final class DockWindow: NSPanel {
    struct IconLayout: Equatable {
        let screenFrame: NSRect
        let size: CGFloat
        let pageCount: Int
        let coversNative: Bool
        let fillsEdge: Bool
        let edgeDistance: Int
        var overflows: Bool { pageCount != 1 }
    }

    private(set) var iconLayout: IconLayout?
    private let root = DockRootView()
    private(set) var items: [DockItem] = []
    private var settings = DockSettings()
    private var metrics = DockMetrics(settings: DockSettings())
    private var placement = DockPlacement(screen: .zero, visible: .zero, edge: .bottom, coversNative: false)
    private(set) var displayID: CGDirectDisplayID = 0
    private var badgesRetired = false

    private var reduceMotion = false
    private var isRevealed = true
    private(set) var overlapShelf: CGRect?  // Only the drawn shelf, in WindowServer coordinates.
    private var overlap = ShelfOverlap()
    // 收起时只等连续触边，显示时只等连续离开。切换状态时丢弃上一段时间。
    private var waiting: (since: Date, segment: DockPlacement.RevealSegment?)?
    var revealScreens = { NSScreen.screens }

    var onHover: ((DockHover) -> Void)?
    var onIconClick: (() -> Void)?
    var onRevealChange: (() -> Void)?
    var onPlacementChange: (() -> Void)?
    var allowsShelf: ((ShelfFolder) -> Bool)?
    var settingsDisplayKey: (() -> String?)?
    var displayedPinSet: UUID?
    var holdsPreview: (() -> Bool)?
    var onChooseWindow: ((DockItem, HoverTarget, @escaping () -> Void) -> Bool)?

    private let mouseLocation: () -> NSPoint

    convenience init(defaults: UserDefaults = .standard, mouseLocation: @escaping () -> NSPoint = { NSEvent.mouseLocation }) {
        self.init(panels: DockPanels(defaults: defaults), mouseLocation: mouseLocation)
    }

    init(panels: DockPanels, mouseLocation: @escaping () -> NSPoint = { NSEvent.mouseLocation }) {
        self.mouseLocation = mouseLocation
        super.init(contentRect: .zero,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        contentView = root
        root.icons.panels = panels
        root.icons.onHoverItem = { [weak self] item, icon, hit in self?.reportHover(item, icon, hit) }
        root.icons.onPress = { [weak self] in self?.onIconClick?() }
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    private var presentedOnDesktop: Bool {
        isVisible && isOnActiveSpace && !isMiniaturized && root.icons.window === self &&
            !root.icons.isHiddenOrHasHiddenAncestor
    }

    /// 菜单或拖放占用图标不代表副本消失。收起原因取自当前窗口，而非用户保存的默认值。
    var copyStatus: CopyStatus {
        guard presentedOnDesktop, iconLayout != nil else { return .unknown }
        if isRevealed { return alphaValue > 0 ? .shown : .unknown }
        return overlapShelf == nil ? .automatic(metrics.orientation) : .overlap(metrics.orientation)
    }

    var visibleIcons: IconsView? {
        guard presentedOnDesktop, isRevealed, alphaValue > 0, !root.icons.holdsShelfOpen else { return nil }
        root.layoutSubtreeIfNeeded()
        return root.icons
    }

    override func orderOut(_ sender: Any?) {
        waiting = nil
        root.icons.browser?.dismiss()
        root.icons.suspendTipAndPaging()
        super.orderOut(sender)
    }

    func screenWillChange() {
        waiting = nil
        clearOverlap()
        root.icons.suspendTipAndPaging()
    }

    func update(items source: [DockItem], settings newSettings: DockSettings, on screen: NSScreen,
                centerTiles: Bool = false, style: DockStyle = DockStyle(), hideOnOverlap: Bool = false,
                resizingIcons: Bool = false) {
        // A pinned file can disclose its contents through the icon alone. Keep the source intact.
        let newItems = root.icons.defaults.presentationProtected
            ? source.filter { $0.kind != .folder && !$0.opensPanel } : source
        let next = DockPlacement(screen: screen.frame, visible: screen.visibleFrame, edge: newSettings.orientation,
                                 coversNative: centerTiles)
        let fitted = next.fitted(style.applying(to: newSettings), items: newItems)
        let nextID = ScreenGeometry.displayID(screen)
        let moved = displayID != nextID || placement.screen != next.screen || placement.visible != next.visible ||
            placement.edge != next.edge || placement.coversNative != next.coversNative ||
            settings.alignment != fitted.alignment || settings.edgeDistance != fitted.edgeDistance
        // 单独调整接缝只取消待唤出，不打断收起或重建图标。
        if settings.seamDwell != fitted.seamDwell {
            settings.seamDwell = fitted.seamDwell
            if !isRevealed && overlapShelf == nil { waiting = nil }
        }
        // 在长栏上拖动滑块时，多个设定值可能得到同一实际尺寸。保留图层和正在进行的交互。
        let sameStrip = resizingIcons && newItems == items && !moved
        if sameStrip && fitted == settings { return }
        let magnificationOnly = sameStrip && fitted.tileSize == settings.tileSize
            && fitted.iconSpacing == settings.iconSpacing

        let wasPaged = root.icons.pages.overflows
        let changedStrip = items != newItems || moved || settings.iconSpacing != fitted.iconSpacing
        if moved || (!hideOnOverlap && (items != newItems || fitted != settings)) { waiting = nil }
        if moved && !placement.shelf.isEmpty {
            onPlacementChange?()
            root.icons.placementWillChange()
        }
        items = newItems
        reduceMotion = style.reduceMotion
        placement = next
        displayID = nextID
        let wasAutohide = settings.autohide && overlapShelf == nil
        settings = fitted
        metrics = DockMetrics(settings: fitted)
        let wasHovering = root.icons.hovering
        if magnificationOnly {
            root.icons.updateMagnification(fitted)
        } else {
            root.configure(items: newItems, settings: fitted, centerTiles: centerTiles, style: style,
                           available: next.available)
        }
        setFrame(next.panel(metrics, items: items), display: true)
        root.layoutSubtreeIfNeeded()
        let usable = next.screen.intersection(next.visible)
        root.icons.tipArea = usable.isEmpty ? .zero : root.icons.convert(convertFromScreen(usable), from: nil)
        placement.shelf = convertToScreen(root.convert(root.shelfFrame, to: nil))
        iconLayout = newItems.isEmpty ? nil : IconLayout(screenFrame: next.screen, size: metrics.base,
            pageCount: root.icons.pages.ranges.count, coversNative: centerTiles,
            fillsEdge: next.edge.length(of: placement.shelf) >= next.available, edgeDistance: fitted.edgeDistance)

        configureVisibility(hideOnOverlap: hideOnOverlap, wasAutohide: wasAutohide)

        if changedStrip && (wasPaged || root.icons.pages.overflows) {
            // 屏幕或模型变化后，同一点可能已经属于别的项目。等指针重新移动。
            root.icons.resetHover()
        } else if wasHovering && isRevealed {
            // Resizing and recentering can move a different slot under a stationary pointer.
            root.layoutSubtreeIfNeeded()
            root.icons.resumeHover(atWindowPoint: convertPoint(fromScreen: mouseLocation()))
        }
        root.icons.browser?.refresh()
    }

    func cacheHiddenSeparators(for group: PinSet) -> Bool {
        guard root.icons.cacheHiddenSeparators(for: group, available: placement.available) else { return false }
        items = root.icons.items
        return true
    }

    func resetHover() { root.icons.resetHover() }

    func updateShelfStyle(_ style: DockStyle) {
        root.updateShelfStyle(style)
    }

    func updateBadges(_ labels: [String: String], mode: NotificationBadgeMode = .number,
                      includeSystemDots: Bool = NotificationBadgeMode.defaultIncludeSystemDots) {
        guard !badgesRetired else { return }
        root.icons.updateBadges(labels, mode: mode, includeSystemDots: includeSystemDots)
    }

    func retireBadges() {
        badgesRetired = true
        root.icons.updateBadges([:])
    }

    func updateWindowCounts(_ counts: [String: Int]) {
        root.icons.updateWindowCounts(counts)
    }

    /// Space the copy takes along its edge; nil while it auto-hides (like the real Dock).
    var reservation: DockReservation? {
        // Never shorten a window to make an overlap disappear, even while temporarily revealed.
        guard overlapShelf == nil, !settings.autohide,
              let screen = ScreenGeometry.screen(withID: displayID) else { return nil }
        return DockReservation(screenFrame: screen.frame, visibleFrame: screen.visibleFrame,
                               orientation: metrics.orientation, inset: placement.inset)
    }

    var diagnostics: String {
        "Copy on display \(displayID): frame \(frame), on screen \(screen.map { ScreenGeometry.displayID($0) } ?? 0), "
            + "visible \(isVisible), alpha \(alphaValue), \(items.count) items"
    }

    // MARK: Window previews

    private func reportHover(_ item: DockItem?, _ rectInView: NSRect, _ hit: NSRect) {
        guard let item else { onHover?(.away); return }
        guard item.kind == .folder || (item.kind == .app && item.isRunning),
              let screen = ScreenGeometry.screen(withID: displayID) else {
            onHover?(.other)
            return
        }
        let target = previewTarget(for: item, icon: rectInView, hit: hit, on: screen)
        onHover?(item.kind == .folder ? .folder(item.url, target) : .app(target))
    }

    func chooseWindow(for item: DockItem, icon: NSRect, fallback: @escaping () -> Void) -> Bool {
        guard let onChooseWindow, let screen = ScreenGeometry.screen(withID: displayID) else { return false }
        let target = previewTarget(for: item, icon: icon, hit: icon, on: screen)
        return onChooseWindow(item, target, fallback)
    }

    private func previewTarget(for item: DockItem, icon rectInView: NSRect, hit: NSRect, on screen: NSScreen) -> HoverTarget {
        let icon = convertToScreen(root.icons.convert(rectInView, to: nil))
        // The previews sit beyond the magnified icons, not over them.
        let anchor = placement.band(along: icon, depth: placement.inset + metrics.overhang)
        let hitArea = convertToScreen(root.icons.convert(hit, to: nil))
        return HoverTarget(bundleID: item.id, anchor: anchor, screen: screen,
                           orientation: metrics.orientation, hitArea: hitArea,
                           pinnedItem: item.pin != nil || item.shelf != nil ? item : nil,
                           folderIsCurrent: root.icons.folderCheck(for: item),
                           onPreviewShown: { [weak icons = root.icons] in icons?.previewShown($0) })
    }

    // MARK: Auto-hide

    private func configureVisibility(hideOnOverlap: Bool, wasAutohide: Bool) {
        guard hideOnOverlap else {
            overlapShelf = nil
            overlap = ShelfOverlap()
            if !settings.autohide || !wasAutohide { setRevealed(!settings.autohide, animated: false) }
            return
        }
        let shelf = ScreenGeometry.quartz(fromCocoa: placement.shelf)
        if overlapShelf != shelf {
            overlapShelf = shelf
            clearOverlap()
        }
    }

    func clearOverlap() {
        guard overlapShelf != nil else { return }
        overlap = ShelfOverlap()
        setRevealed(true, animated: false)
    }

    func receiveOverlap(_ hit: Bool?, for shelf: CGRect, started: Date, now: Date) {
        guard overlapShelf == shelf else { return } // A relayout may have replaced the sampled shelf.
        overlap.receive(hit, started: started, now: now)
        if !overlap.confirmed && !isRevealed { setRevealed(true, animated: hit != nil) }
    }

    private func atRevealEdge(_ mouse: NSPoint) -> Bool {
        placement.band(along: placement.shelf, depth: 3, extra: metrics.base * 2).contains(mouse)
    }

    private func setRevealed(_ revealed: Bool, animated: Bool) {
        let changed = isRevealed != revealed
        isRevealed = revealed
        waiting = nil
        ignoresMouseEvents = !revealed
        if !revealed {
            root.icons.organizer?.dismiss()
            root.icons.browser?.dismiss()
            root.icons.resetHover()
        }
        if animated && !reduceMotion {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = overlapShelf == nil ? max(0.05, 0.25 * settings.autohideTimeModifier)
                    : ShelfOverlapConstants.fadeDuration
                self.animator().alphaValue = revealed ? 1 : 0
            } completionHandler: { [weak self] in
                if revealed && changed && self?.isRevealed == true { self?.onRevealChange?() }
            }
        } else {
            alphaValue = revealed ? 1 : 0
        }
        if changed { onRevealChange?() }
    }

    /// Called about 20 times per second. The window is taller than the shelf (room for magnified
    /// icons, bounce and labels): above the shelf, clicks must reach the windows below.
    func pointerTick(mouse: NSPoint) {
        // 保持按下时的事件接收者，直到收到离区后的松手。
        guard isRevealed, root.icons.organizer?.drag == nil else { return }
        let point = convertPoint(fromScreen: mouse)
        let wants = frame.contains(mouse) && root.icons.wantsMouse(atWindowPoint: point)
        let entering = ignoresMouseEvents && wants
        if ignoresMouseEvents == wants { ignoresMouseEvents = !wants }
        guard wants else { root.icons.endHover(); return }
        // 刚从穿透切回时，后续 mouseMoved 仍可能发给同屏底图。只补进入和移动，
        // 翻页或隐私变化已重置的悬停不能靠静止的指针重新触发。
        if placement.coversNative, entering || root.icons.hovering {
            root.icons.syncCoveredHover(atWindowPoint: point)
        }
    }

    private func waitStart(at now: Date, on segment: DockPlacement.RevealSegment? = nil) -> Date {
        if let waiting, waiting.segment == segment { return waiting.since }
        waiting = (now, segment)
        return now
    }

    private func revealSegment(at point: NSPoint) -> DockPlacement.RevealSegment? {
        var layout = [CGDirectDisplayID: NSRect]()
        for screen in revealScreens() {
            let id = ScreenGeometry.displayID(screen)
            guard layout.updateValue(screen.frame, forKey: id) == nil else { return nil }
        }
        guard displayID != 0, layout[displayID] == placement.screen else { return nil }
        return placement.revealSegment(at: point, layout: layout)
    }

    private func readyToReveal(at mouse: NSPoint, now: Date) -> Bool {
        let delay = settings.revealDelay.seconds(system: settings.autohideDelay)
        guard let minimum = settings.seamDwell else {
            return now.timeIntervalSince(waitStart(at: now)) >= delay
        }
        guard let segment = revealSegment(at: mouse) else { waiting = nil; return false }
        let required = segment.shared ? minimum.effectiveDelay(delay) : delay
        guard now >= waitStart(at: now, on: segment).addingTimeInterval(required) else { return false }
        guard segment.layout.count > 1 else { return true }
        // 同一轮可能逐个处理多块屏幕。真正弹出前，复核指针仍在原屏同一段触发带内。
        let current = mouseLocation()
        guard atRevealEdge(current), revealSegment(at: current) == segment else { waiting = nil; return false }
        return true
    }

    /// Called about 20 times per second while auto-hide is active.
    func autohideTick(mouse: NSPoint, now: Date = Date()) {
        if overlapShelf != nil {
            overlap.expire(at: now)
            guard overlap.confirmed else {
                if !isRevealed { setRevealed(true, animated: false) }
                waiting = nil
                return
            }
        } else if !settings.autohide { return }
        let browsing = (overlapShelf == nil || root.icons.pages.overflows) && root.icons.browser != nil
        if root.icons.holdsShelfOpen || holdsPreview?() == true ||
            root.icons.panels.dragWindows?.owns(self) == true || browsing {
            waiting = nil
            return
        }
        if isRevealed {
            // 从物理屏边到放大图标的整段都保持显示，空隙不参与 pointerTick 命中。
            let active = placement.band(along: placement.shelf, depth: placement.inset + metrics.overhang + 12,
                                        extra: metrics.base * 2)
            if active.contains(mouse) { waiting = nil; return }
            let delay = overlapShelf == nil ? settings.retractDelay : .ms150
            if now.timeIntervalSince(waitStart(at: now)) > delay.seconds { setRevealed(false, animated: true) }
        } else if atRevealEdge(mouse) {
            if overlapShelf != nil || readyToReveal(at: mouse, now: now) {
                setRevealed(true, animated: true)
            }
        } else {
            waiting = nil
        }
    }
}

/// The display loop needs only the Dock geometry and the readiness of its backing.
protocol DockMonitoring {
    var visibleDock: VisibleDock? { get }
    var dockDisplay: CGDirectDisplayID? { get }
    func badgeLabels() -> [String: String]
    func trackBounds(_ enabled: Bool)
}

extension RealDockWatcher: DockMonitoring {}

@MainActor
protocol DockCovering: AnyObject {
    var onVisibilityChange: (() -> Void)? { get set }
    var coveredDisplay: CGDirectDisplayID? { get }
    var statusUpdates: AnyPublisher<DockCoverStatus?, Never> { get }
    func monitor(_ currentRegion: @escaping () -> DockCoverRegion?)
    func retry(_ region: DockCoverRegion)
    func reset()
    var diagnostics: String { get }
    func update(_ region: DockCoverRegion?)
}

extension DockCovering {
    // 没有首帧信号时，不从“尚未显示”推断“正在采集”。
    var statusUpdates: AnyPublisher<DockCoverStatus?, Never> { Empty().eraseToAnyPublisher() }
    func monitor(_ currentRegion: @escaping () -> DockCoverRegion?) {}
    func retry(_ region: DockCoverRegion) {}
    func reset() { update(nil) }
}

extension DockCover: DockCovering {}

@MainActor
final class DockController: ObservableObject {
    private static let includePrimaryKey = GeneralPreference.includePrimaryScreen.key

    /// One copy per display, keyed by display id (stable when displays are added, removed or reordered).
    private var windows: [CGDirectDisplayID: DockWindow] = [:]
    /// One unfiltered list per effective choice (nil = system), shared by copies and window samples.
    private var itemsByGroup: [UUID?: [DockItem]] = [:]
    private var shelf: ShelfFolders
    private var regularApplications: [NSRunningApplication] = []
    private var runningApplicationsObservation: NSKeyValueObservation?
    private var policyObservations: [NSRunningApplication: NSKeyValueObservation] = [:]
    @Published private(set) var settings = DockSettings()
    private var style = DockStyle()
    var reduceMotion: Bool { style.reduceMotion }
    var readReduceMotion = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    var increaseContrast: Bool { style.increaseContrast }
    var reduceTransparency: Bool { style.reduceTransparency }
    var readReduceTransparency = { NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }
    var readIncreaseContrast = { NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast }
    private typealias Profile = (key: String, preferences: DisplayPreferences)
    private var profiles: [CGDirectDisplayID: Profile] = [:]
    private var disabledDisplays: [CGDirectDisplayID: String] = [:]
    private var fallbackDisplay: CGDirectDisplayID?
    private var coverUnavailable: CopyStatus = .unknown
    @Published private var coverStatus: DockCoverStatus?
    private var lastRaw: NSDictionary = [:]
    private var prefsTimer: Timer?
    private var autohideTimer: Timer?
    private var screenWork: [DispatchWorkItem] = []

    var onHover: ((DockHover) -> Void)?
    var onDismissPreviews: (() -> Void)?
    weak var previews: PreviewController?
    weak var folderPreviews: FolderPreviewController?
    private weak var hoverSource: DockWindow?
    private var hoverDisplay: CGDirectDisplayID?
    let panels: DockPanels
    var defaults: UserDefaults { panels.defaults }
    private let realDock: DockMonitoring
    private let cover: DockCovering
    private let privacy: PreviewPrivacy
    private var privacyObservers = Set<AnyCancellable>()
    private let present: @MainActor (DockWindow) -> Void
    private var badgeLabels: [String: String] = [:]
    private var badgeGeneration = 0
    private var windowSample = DockWindowSample()
    private(set) var countRefresh: Task<Void, Never>?
    private var countingWindows = false
    private var sampleDisplays: [MoveDisplay] = []
    private var overlapDisplays = Set<CGDirectDisplayID>()
    private var fullScreenDisplays: [MoveDisplay] = []
    private var yieldedDisplays = Set<CGDirectDisplayID>()
    private var fullScreenReadStarted: TimeInterval = 0
    private(set) var fullScreenRefresh: Task<Void, Never>?
    var readFullScreen: @Sendable ([MoveDisplay]) -> Set<CGDirectDisplayID> = { NativeFullScreenWindow.read($0) }
    var fullScreenNow = { ProcessInfo.processInfo.systemUptime }
    var independentDisplay: (MoveDisplay) -> Bool = {
        CGDisplayIsOnline($0.id) != 0 && CGDisplayIsActive($0.id) != 0 && CGDisplayIsAsleep($0.id) == 0 &&
            CGDisplayIsInMirrorSet($0.id) == 0 && CGDisplayIsInHWMirrorSet($0.id) == 0 && CGDisplayBounds($0.id) == $0.frame
    }
    private lazy var shiftTray = ShiftTrayController(defaults: defaults, privacy: privacy, store: panels.trayStore)
    private var changingScreens = false
    var buildItems = DockModel.items(settings:applications:defaults:fixed:)
    var activateItem = DockActions.activate
    var connectedScreens = { NSScreen.screens }
    var mouseLocation = { NSEvent.mouseLocation }
    var displayKey = ScreenGeometry.displayKey
    var readWindows: (@Sendable ([pid_t: String], [MoveDisplay], [CGDirectDisplayID: CGRect]) -> DockWindowCounts?)?

    init(realDock: DockMonitoring, defaults: UserDefaults = .standard, cover: DockCovering? = nil,
         privacy: PreviewPrivacy? = nil, pinSets: PinSetStore? = nil,
         present: @escaping @MainActor (DockWindow) -> Void = { $0.orderFrontRegardless() }) {
        self.realDock = realDock
        self.shelf = ShelfFolders.load(defaults) ?? ShelfFolders()
        self.panels = DockPanels(defaults: defaults)
        if let pinSets { self.panels.pinSets = pinSets }
        self.cover = cover ?? DockCover(defaults: defaults)
        self.privacy = privacy ?? PreviewPrivacy(defaults: defaults)
        self.present = present
        panels.pinSets.changed.sink { [weak self] stripChanged in
            if stripChanged { self?.replacePins() }
            else { self?.refreshPinSeparators() }
        }.store(in: &privacyObservers)
        panels.dragWindows = DragWindowController(defaults: defaults, privacy: self.privacy)
        panels.dragWindows?.onBegin = { [weak self] in self?.dismissPreviews() }
        NotificationCenter.default.publisher(for: ShelfFolderDefaults.changed, object: defaults)
            .sink { [weak self] _ in
                guard let self else { return }
                self.shelf = ShelfFolders.load(defaults) ?? ShelfFolders()
                self.layoutWindows(change: .pins)
            }.store(in: &privacyObservers)
        self.privacy.invalidated.sink { [weak self] in
            guard let self else { return }
            self.dockBoundsChanged()
            if self.shelf.enabled && !self.privacy.presentationProtected { self.layoutWindows(change: .pins) }
        }.store(in: &privacyObservers)
        self.privacy.captureChanged.sink { [weak self] in self?.dockBoundsChanged() }
            .store(in: &privacyObservers)
        self.privacy.presentationChanged.sink { [weak self] protected in
            self?.presentationChanged(protected)
        }.store(in: &privacyObservers)
        self.cover.onVisibilityChange = { [weak self] in
            guard let self else { return }
            // 首帧到达前系统 Dock 可能已排入预览，不能留下它，也不能打断其他屏的副本。
            if self.cover.coveredDisplay != nil, self.hoverSource == nil { self.dismissPreviews() }
            self.syncMirrors(refreshExisting: false)
        }
        self.cover.monitor { [weak self] in self?.coverRequest().region }
        self.cover.statusUpdates.removeDuplicates().assign(to: &$coverStatus)
    }

    deinit {
        countRefresh?.cancel()
        fullScreenRefresh?.cancel()
        runningApplicationsObservation?.invalidate()
        // Stop observing before the dictionary releases the application objects.
        policyObservations.values.forEach { $0.invalidate() }
    }

    /// By default the display showing the real Dock gets no copy.
    var includePrimaryScreen: Bool {
        get { GeneralPreference.includePrimaryScreen.value(in: defaults) }
        set {
            if !newValue { cover.reset() }
            defaults.set(newValue, forKey: Self.includePrimaryKey)
            realDock.trackBounds(newValue)
            refreshDisplayPreferences()
        }
    }

    /// A shortcut may temporarily hide all copies without changing any saved display settings.
    @Published var copiesHidden = false {
        didSet {
            guard copiesHidden != oldValue else { return }
            refreshDisplayPreferences()
        }
    }

    static func mirrorTargets(connected: [CGDirectDisplayID], native: CGDirectDisplayID?,
                              covered: CGDirectDisplayID?, enabled: Set<CGDirectDisplayID>) -> Set<CGDirectDisplayID> {
        guard let primary = connected.first else { return [] }
        // The display currently showing the real Dock (nil: unknown, the primary display is assumed).
        // A stale id (display just unplugged) falls back to the primary display.
        let real = native.flatMap { connected.contains($0) ? $0 : nil } ?? primary
        var targets = enabled.intersection(connected)
        if covered != real { targets.remove(real) }
        return targets
    }

    @objc private func refreshDisplayPreferences(_ notification: Notification? = nil) {
        let motion = readReduceMotion()
        let contrast = readIncreaseContrast()
        let reduced = readReduceTransparency()
        if contrast != increaseContrast || reduced != reduceTransparency || motion != reduceMotion {
            objectWillChange.send()
        }
        let oldStyle = style
        style = DockStyle.load(defaults: defaults)
        style.reduceMotion = motion
        style.reduceTransparency = reduced
        style.increaseContrast = contrast
        let previous = profiles
        profiles.removeAll(keepingCapacity: true)
        var disabled = [CGDirectDisplayID: String]()
        if !copiesHidden {
            let screens = connectedScreens()
            // 与屏幕选择器一致：两个设备共用一个键时，不把同一份自定样式套到两块屏上。
            for (key, matches) in Dictionary(grouping: screens, by: displayKey) {
                var preferences = DisplayPreferences.load(for: key, defaults: defaults)
                guard preferences.isEnabled else {
                    for screen in matches { disabled[ScreenGeometry.displayID(screen)] = key }
                    continue
                }
                if matches.count != 1 { preferences.shelf = nil }
                for screen in matches { profiles[ScreenGeometry.displayID(screen)] = (key, preferences) }
            }
        }
        if disabled != disabledDisplays {
            disabledDisplays = disabled
            objectWillChange.send()
        }
        refreshFullScreen(onlyIfChanged: true)
        if notification != nil, oldStyle.reduceMotion == style.reduceMotion,
           oldStyle.appearance.showsWindowCounts == style.appearance.showsWindowCounts,
           updateInPlace(from: previous, oldStyle: oldStyle) { return }
        let overrides = Set(profiles.values.compactMap(\.preferences.pinSetID))
        panels.pinSets.trackDisplayOverrides(overrides)
        let global = panels.pinSets.active?.id
        itemsByGroup = itemsByGroup.filter { $0.key == global || $0.key.map(overrides.contains) == true }
        for (id, window) in windows where previous[id]?.preferences.pinSetID != profiles[id]?.preferences.pinSetID {
            resetStripHover(in: window)
        }
        updateCover()
        syncMirrors(refreshExisting: true)
    }

    /// 角标或底板变化时保留图层与进行中的点击。布局、运行或最近应用变化只重排对应的已有副本。
    private func updateInPlace(from previous: [CGDirectDisplayID: Profile], oldStyle: DockStyle) -> Bool {
        guard previous.count == profiles.count else { return false }
        var relayout = Set<CGDirectDisplayID>()
        for (id, profile) in profiles {
            guard var old = previous[id], old.key == profile.key else { return false }
            old.preferences.notificationBadge = profile.preferences.notificationBadge
            old.preferences.includeSystemDots = profile.preferences.includeSystemDots
            old.preferences.hideInFullScreen = profile.preferences.hideInFullScreen
            old.preferences.shelf = profile.preferences.shelf
            if old.preferences != profile.preferences {
                old.preferences.orientation = profile.preferences.orientation
                old.preferences.alignment = profile.preferences.alignment
                old.preferences.edgeDistance = profile.preferences.edgeDistance
                old.preferences.revealDelay = profile.preferences.revealDelay
                old.preferences.protectSeams = profile.preferences.protectSeams
                old.preferences.seamDwell = profile.preferences.seamDwell
                old.preferences.retractDelay = profile.preferences.retractDelay
                old.preferences.tileSize = profile.preferences.tileSize
                old.preferences.iconSpacing = profile.preferences.iconSpacing
                old.preferences.hoverMagnification = profile.preferences.hoverMagnification
                old.preferences.magnificationPercent = profile.preferences.magnificationPercent
                old.preferences.runningItems = profile.preferences.runningItems
                old.preferences.recentApps = profile.preferences.recentApps
                guard old.preferences == profile.preferences else { return false }
                relayout.insert(id)
            }
        }
        for (id, profile) in profiles {
            let old = previous[id]?.preferences
            if old?.notificationBadge != profile.preferences.notificationBadge ||
                old?.includeSystemDots != profile.preferences.includeSystemDots {
                updateBadges(on: id)
            }
        }
        updateShelves(from: previous, oldStyle: oldStyle)
        if !relayout.isEmpty {
            for screen in connectedScreens() {
                let id = ScreenGeometry.displayID(screen)
                guard relayout.contains(id), let window = windows[id] else { continue }
                layout(window, on: screen, change: .display)
            }
            // 进入或离开「本屏运行项」时，重新判断是否还需要分屏采样。
            if relayout.contains(where: { previous[$0]?.preferences.runningItems != profiles[$0]?.preferences.runningItems }) {
                updateWindowSampling()
            }
        }
        return true
    }

    /// 材质、着色、边线和投影只重绘已有底板，不重建图标、不启动底图或窗口采样。
    @objc private func refreshShelfStyle() {
        let oldStyle = style
        style.shelfMaterial = DockShelfMaterial.load(defaults: defaults)
        style.shelfTint = DockShelfTint.load(defaults: defaults)
        style.shelfBorder = DockShelfBorder.load(defaults: defaults)
        style.shelfShadow = DockShelfShadow.load(defaults: defaults)
        updateShelves(from: profiles, oldStyle: oldStyle)
    }

    private func updateShelves(from previous: [CGDirectDisplayID: Profile], oldStyle: DockStyle) {
        for (id, window) in windows {
            guard let next = profiles[id]?.preferences.resolvedStyle(style),
                  previous[id]?.preferences.resolvedStyle(oldStyle) != next else { continue }
            window.updateShelfStyle(next)
        }
    }

    func observeDisplayPreferences() {
        for name in [DockShelfMaterial.didChange, ShelfTintDefaults.didChange, DockShelfBorder.didChange,
                     DockShelfShadow.didChange] {
            NotificationCenter.default.addObserver(self, selector: #selector(refreshShelfStyle), name: name, object: defaults)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(refreshDisplayPreferences(_:)),
                                               name: DisplayPreferenceConstants.didChange, object: defaults)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(refreshDisplayPreferences(_:)),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didWakeNotification,
                     NSWorkspace.screensDidWakeNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(
                self, selector: #selector(fullScreenContextChanged), name: name, object: nil)
        }
    }

    func start() {
        shiftTray.refresh()
        if !privacy.presentationProtected { TrashState.refresh() }
        lastRaw = DockSettings.rawSnapshot(includeFiles: !privacy.presentationProtected)
        refreshBadges()
        observeRunningApplications()
        reconcileWindows()
        observeDisplayPreferences()

        // Displays plugged / unplugged / reconfigured
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification,
                                               object: nil)
        // Changes to the main Dock: preferences notification + periodic check
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(checkPreferences),
                                                            name: NSNotification.Name("com.apple.dock.prefchanged"),
                                                            object: nil)
        let t = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkPreferences() }
        }
        RunLoop.main.add(t, forMode: .common)
        prefsTimer = t
    }

    private func observeRunningApplications() {
        let workspace = NSWorkspace.shared
        // Observe list changes to catch launches and quits, including background apps.
        runningApplicationsObservation = workspace.observe(\.runningApplications) { [weak self] _, _ in
            DispatchQueue.main.async {
                if let self, self.syncApplicationObservers(NSWorkspace.shared.runningApplications) {
                    self.refreshItems()
                }
            }
        }
        syncApplicationObservers(workspace.runningApplications)
    }

    @discardableResult
    private func syncApplicationObservers(_ applications: [NSRunningApplication]) -> Bool {
        let departed = Set(policyObservations.keys).subtracting(applications)
        for application in departed {
            policyObservations.removeValue(forKey: application)?.invalidate()
        }
        let previousCount = regularApplications.count
        if !departed.isEmpty {
            regularApplications.removeAll(where: departed.contains)
        }
        var changed = regularApplications.count != previousCount
        for application in applications where policyObservations[application] == nil {
            // An app can lose or gain its Dock icon while the same process stays alive.
            policyObservations[application] = application.observe(\.activationPolicy) { [weak self] application, _ in
                DispatchQueue.main.async {
                    if let self, self.policyObservations[application] != nil, self.updateApplicationRole(application) {
                        self.refreshItems()
                    }
                }
            }
            if updateApplicationRole(application) { changed = true }
        }
        return changed
    }

    private func updateApplicationRole(_ application: NSRunningApplication) -> Bool {
        let index = regularApplications.firstIndex(of: application)
        if application.activationPolicy == .regular {
            guard index == nil else { return false }
            regularApplications.append(application)
        } else {
            guard let index else { return false }
            regularApplications.remove(at: index)
        }
        return true
    }

    /// macOS posts several notifications while displays are reconfigured, sometimes with a
    /// transient list of screens: reconcile once things settle, then once more a bit later.
    @objc private func screensChanged() {
        let wasNative = fullScreenDisplays.first { $0.id == realDock.dockDisplay }
        let lostNative = wasNative.map { $0.current(in: fullScreenTargets()) == nil } ?? false
        changingScreens = true
        cancelFullScreenRead()
        // 拔屏后即使编号复用，也不能展示旧底图。其他屏发生变化时不停止本屏的流。
        if lostNative, let native = wasNative {
            cover.update(nil)
            removeCopy(native.id)
        }
        objectWillChange.send()
        panels.browser?.dismiss()
        clearBadges()
        cancelWindowRead()
        windows.values.forEach { $0.screenWillChange() }
        screenWork.forEach { $0.cancel() }
        screenWork = [0.3, 1.5].map { delay in
            let work = DispatchWorkItem { [weak self] in
                self?.changingScreens = false
                self?.reconcileWindows()
                self?.refreshFullScreen()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
            return work
        }
    }

    private func presentationChanged(_ protected: Bool) {
        if protected { panels.browser?.dismiss() }
        shelf = ShelfFolders.load(defaults) ?? ShelfFolders()
        // A relayout normally resumes a hover. This transition must require a fresh pointer event.
        hoverSource = nil
        hoverDisplay = nil
        windows.values.forEach { $0.resetHover() }
        if protected {
            clearBadges()
            windows.values.forEach { $0.clearOverlap() }
        } else if prefsTimer != nil {
            // A refresh during protection deliberately omitted persistent-others.
            itemsByGroup.removeAll(keepingCapacity: true)
        }
        if protected { updateWindowSampling() }
        layoutWindows()
        refreshFullScreen(onlyIfChanged: true)
        if !protected { updateWindowSampling() }
    }

    private func clearBadges() {
        badgeGeneration &+= 1
        badgeLabels = [:]
        windows.values.forEach { $0.updateBadges([:]) }
    }

    private func updateBadges(on id: CGDirectDisplayID) {
        let preferences = profiles[id]?.preferences
        windows[id]?.updateBadges(badgeLabels, mode: preferences?.notificationBadge ?? .hidden,
                                  includeSystemDots: preferences?.includeSystemDots == true)
    }

    func refreshBadges() {
        guard !privacy.presentationProtected, !changingScreens else { return }
        let generation = badgeGeneration
        let labels = realDock.badgeLabels()
        // 读取期间可能先进入又退出演示保护，或移除副本，旧样本不能补回。
        guard generation == badgeGeneration, labels != badgeLabels else { return }
        badgeLabels = labels
        for id in windows.keys { updateBadges(on: id) }
    }

    private func cancelWindowRead() {
        countRefresh?.cancel()
        countRefresh = nil
    }

    /// 只采样已开启的独立屏。使用完整桌面坐标，不把可用区或系统 Dock 的位置当全屏证据。
    private func fullScreenTargets() -> [MoveDisplay] {
        guard !copiesHidden, !privacy.presentationProtected, !defaults.presentationProtected,
              profiles.values.contains(where: { $0.preferences.hideInFullScreen }) else { return [] }
        let displays = connectedScreens().map {
            MoveDisplay(id: ScreenGeometry.displayID($0), key: displayKey($0),
                        frame: ScreenGeometry.quartz(fromCocoa: $0.frame),
                        visible: ScreenGeometry.quartz(fromCocoa: $0.visibleFrame))
        }
        return displays.filter { display in
            let id = display.id
            return id != 0 && profiles[id]?.key == display.key && profiles[id]?.preferences.hideInFullScreen == true
                && display.current(in: displays) != nil && !displays.contains { $0.id != id && $0.frame.intersects(display.frame) }
                && independentDisplay(display)
        }
    }

    private func cancelFullScreenRead() {
        fullScreenRefresh?.cancel()
        fullScreenRefresh = nil
    }

    @objc private func fullScreenContextChanged() {
        cancelFullScreenRead()
        refreshFullScreen()
    }

    /// 复用每秒的偏好检查，即使副本已经收起也要能发现退出。AX 等待不阻塞重叠与计数。
    func refreshFullScreen(onlyIfChanged: Bool = false) {
        guard !changingScreens else { return }
        let targets = fullScreenTargets()
        let now = fullScreenNow()
        let lifetime = DisplayPreferenceConstants.fullScreenSampleLifetime
        if targets != fullScreenDisplays {
            cancelFullScreenRead()
            let retained = fullScreenDisplays.compactMap { $0.current(in: targets)?.id }
            fullScreenDisplays = targets
            yieldCopies(on: yieldedDisplays.intersection(retained))
        } else if onlyIfChanged { return }
        guard !targets.isEmpty else { return }
        if now - fullScreenReadStarted >= lifetime {
            cancelFullScreenRead()
            yieldCopies(on: [])
        }
        guard fullScreenRefresh == nil else { return }
        fullScreenReadStarted = now
        fullScreenRefresh = Task { [weak self, readFullScreen] in
            guard !Task.isCancelled else { return }
            let read = Task.detached(priority: .utility) {
                Task.isCancelled ? [] : readFullScreen(targets)
            }
            let result = await withTaskCancellationHandler { await read.value } onCancel: { read.cancel() }
            guard !Task.isCancelled, let self else { return }
            self.fullScreenRefresh = nil
            let live = self.fullScreenTargets()
            let current = targets.compactMap { $0.current(in: live)?.id }
            let fresh = (0..<lifetime).contains(self.fullScreenNow() - now)
            self.yieldCopies(on: fresh ? result.intersection(current) : [])
        }
    }

    private func yieldCopies(on displays: Set<CGDirectDisplayID>) {
        guard yieldedDisplays != displays else { return }
        let changed = yieldedDisplays.symmetricDifference(displays)
        objectWillChange.send()
        yieldedDisplays = displays
        if let hoverDisplay, displays.contains(hoverDisplay) { dismissPreviews() }
        if let native = realDock.dockDisplay, changed.contains(native) { updateCover() }
        syncMirrors(refreshExisting: false)
    }

    private func updateWindowSampling() {
        let allowed = !privacy.presentationProtected && !windows.isEmpty
        let local = allowed && windows.keys.contains { profiles[$0]?.preferences.runningItems == .local }
        let overlap = allowed ? Set(windows.compactMapValues(\.overlapShelf).keys) : []
        let enabled = allowed && (local || style.appearance.showsWindowCounts || !overlap.isEmpty)
        // Include screens without a copy so their windows cannot be attributed to another screen.
        let displays = local ? MoveDisplay.connected() : []
        guard enabled != countingWindows || displays != sampleDisplays || overlap != overlapDisplays else { return }
        cancelWindowRead()
        sampleDisplays = displays
        overlapDisplays = overlap
        countingWindows = enabled
        guard enabled else {
            windowSample = DockWindowSample()
            return
        }
        // Surviving keys keep their last result until the new topology is sampled.
        refreshWindowCounts()
    }

    /// Use one background snapshot per refresh for all displays. Never sample when disabled.
    func refreshWindowCounts() {
        guard countingWindows, !privacy.presentationProtected, !changingScreens, countRefresh == nil else { return }
        var owners: [pid_t: String] = [:]
        var installations: [pid_t: String] = [:]
        for app in regularApplications {
            owners[app.processIdentifier] = app.bundleIdentifier
            installations[app.processIdentifier] = app.bundleURL?.standardizedFileURL.path
        }
        let shelves = windows.compactMapValues(\.overlapShelf)
        let started = Date()
        let read = readWindows ?? { [installations] in
            DockWindowCounts.read(owners: $0, displays: $1, installations: installations, shelves: $2)
        }
        countRefresh = Task { [weak self, owners, sampleDisplays] in
            guard !Task.isCancelled else { return }
            let sample = Task.detached(priority: .utility) {
                Task.isCancelled ? nil : read(owners, sampleDisplays, shelves)
            }
            let counts = await withTaskCancellationHandler { await sample.value } onCancel: { sample.cancel() }
            guard !Task.isCancelled, let self else { return }
            self.countRefresh = nil
            if self.windowSample.receive(counts) { self.layoutWindows(change: .sample) }
            // A resize or change to local running items may have moved a shelf since the read.
            let now = Date()
            for (id, shelf) in shelves {
                self.windows[id]?.receiveOverlap(counts?.overlapping.contains(id), for: shelf, started: started, now: now)
            }
        }
    }

    /// Re-reads Dock preferences, badges and Trash state.
    @objc func checkPreferences() {
        shiftTray.refresh()
        panels.pinSets.checkInstallations()
        refreshBadges()   // badge changes do not change the Dock preferences
        refreshWindowCounts()
        refreshFullScreen()
        let trashChanged = !privacy.presentationProtected && TrashState.refresh()   // empty <-> full Trash icon
        let raw = DockSettings.rawSnapshot(includeFiles: !privacy.presentationProtected)
        if !raw.isEqual(lastRaw) {
            lastRaw = raw
            reconcileWindows()
            return
        }
        if trashChanged { refreshItems() }
        else { refreshAccessoryItems() }
    }

    func refreshAccessoryItems() {
        var changed = false
        for index in itemsByGroup.values.indices {
            if DockModel.syncFileTray(in: &itemsByGroup.values[index], defaults: defaults) { changed = true }
            if DockModel.syncWindowPins(in: &itemsByGroup.values[index], defaults: defaults) { changed = true }
            if DockModel.syncLaunchGroups(in: &itemsByGroup.values[index], defaults: defaults) { changed = true }
        }
        if changed { layoutWindows() }
    }

    private func coverRequest() -> (region: DockCoverRegion?, unavailable: CopyStatus) {
        guard includePrimaryScreen else { return (nil, .native) }
        guard !privacy.noScreenCapture, !defaults.noScreenCapture else { return (nil, .noScreenCapture) }
        // 原生全屏也可能收起系统程序坞，届时不能依赖 visibleDock 才能解释让位原因。
        if let id = realDock.dockDisplay, yieldedDisplays.contains(id), profiles[id]?.preferences.hideOnOverlap == false {
            return (nil, .nativeFullScreen)
        }
        guard !copiesHidden, !changingScreens, let dock = realDock.visibleDock, dock.pid > 0,
              dock.displayID != 0, dock.displayID == realDock.dockDisplay,
              let profile = profiles[dock.displayID] else { return (nil, .unknown) }
        guard !profile.preferences.hideOnOverlap else { return (nil, .nativeOverlap) }
        let screens = connectedScreens()
        let matches = screens.filter { displayKey($0) == profile.key }
        guard UUID(uuidString: profile.key) != nil, matches.count == 1, let screen = matches.first,
              ScreenGeometry.displayID(screen) == dock.displayID,
              CGDisplayIsOnline(dock.displayID) != 0, CGDisplayIsActive(dock.displayID) != 0,
              CGDisplayIsAsleep(dock.displayID) == 0,
              ScreenGeometry.quartz(fromCocoa: screen.frame) == CGDisplayBounds(dock.displayID)
        else { return (nil, .unknown) }
        // A queued retry can run before a display preference notification has been handled.
        let current = DisplayPreferences.load(for: profile.key, defaults: defaults)
        guard current.isEnabled, !current.hideOnOverlap else { return (nil, .unknown) }
        let policy = privacy.policy()
        guard !defaults.presentationProtected, policy.allowsPanel(on: profile.key) else {
            return (nil, policy.displays.contains { $0.id == profile.key } ? .restricted : .unknown)
        }
        let region = DockCoverRegion(dock: dock, display: CGDisplayBounds(dock.displayID),
                                     settings: settings, scale: screen.backingScaleFactor, displayKey: profile.key)
        return (region, region == nil ? .unsupported : .unknown)
    }

    private func updateCover() {
        let request = coverRequest()
        if request.unavailable != coverUnavailable {
            coverUnavailable = request.unavailable
            objectWillChange.send()
        }
        cover.update(request.region)
    }

    func dockBoundsChanged() {
        let wasCovered = cover.coveredDisplay
        updateCover()
        if wasCovered != cover.coveredDisplay { syncMirrors(refreshExisting: false) }
    }

    private func resetStripHover(in window: DockWindow) {
        // Do not resume the previous slot under a stationary pointer. A pending drag and
        // a deferred single-click are retired by IconsView.configure during the update.
        if hoverSource === window { dismissPreviews() }
        window.resetHover()
    }

    private func replacePins() {
        itemsByGroup.removeAll(keepingCapacity: true)
        layoutWindows(change: .pins)
    }

    /// 只编辑装饰时不重读系统项目。改名或首个有效应用的标记变化无需重排。
    private func refreshPinSeparators() {
        guard let group = panels.pinSets.active, var items = itemsByGroup[group.id],
              DockModel.syncPinSeparators(in: &items, for: group) else { return }
        itemsByGroup[group.id] = items
        for screen in connectedScreens() {
            let id = ScreenGeometry.displayID(screen)
            guard let window = windows[id], let profile = profiles[id],
                  panels.pinSets.effective(for: profile.preferences)?.id == group.id,
                  !window.cacheHiddenSeparators(for: group) else { continue }
            layout(window, on: screen, change: .pins)
        }
    }

    private func refreshItems() {
        cancelWindowRead()
        itemsByGroup.removeAll(keepingCapacity: true)
        layoutWindows()
    }

    private func modelItems(for group: PinSet?) -> [DockItem] {
        if let items = itemsByGroup[group?.id] { return items }
        let items = buildItems(settings, regularApplications, defaults, group)
        itemsByGroup[group?.id] = items
        return items
    }

    /// Delayed actions must still belong to this copy, not just to a saved path or a global group.
    private func allowsShelf(_ folder: ShelfFolder, on window: DockWindow) -> Bool {
        let id = window.displayID
        guard !changingScreens, !copiesHidden, windows[id] === window, let profile = profiles[id],
              let screen = connectedScreens().first(where: { ScreenGeometry.displayID($0) == id }),
              displayKey(screen) == profile.key, privacy.policy().allowsPanel(on: profile.key) else { return false }
        let current = DisplayPreferences.load(for: profile.key, defaults: defaults)
        return current.isEnabled && current.pinSetID == profile.preferences.pinSetID &&
            folder.scope.allows(panels.pinSets.effective(for: current)?.id)
    }

    /// 只借用按键时已显示的这一个副本。后续按键既不重读指针，也不创建或唤出副本。
    func browseCopy(on id: CGDirectDisplayID, isCurrent: @escaping () -> Bool) {
        guard panels.organizer == nil, panels.browser == nil, id != 0, let copy = windows[id], let icons = copy.visibleIcons else { return }
        let screen = { [weak self, weak copy] () -> NSScreen? in
            guard let self, let copy, isCurrent(), !self.changingScreens, !self.copiesHidden,
                  !self.defaults.presentationProtected, self.panels.dragWindows?.active != true,
                  self.windows[id] === copy, copy.displayID == id, copy.visibleIcons != nil,
                  let screen = self.connectedScreens().first(where: { ScreenGeometry.displayID($0) == id }),
                  let profile = self.profiles[id], profile.key == self.displayKey(screen),
                  copy.iconLayout?.screenFrame == screen.frame,
                  self.realDock.dockDisplay != id || self.cover.coveredDisplay == id else { return nil }
            let display = DisplayPreferences.load(for: profile.key, defaults: self.defaults)
            guard display.isEnabled, display.pinSetID == profile.preferences.pinSetID else { return nil }
            return screen
        }
        guard screen() != nil else { return }
        if icons.pages.usesMore { return icons.showMore(isCurrent: isCurrent) }
        icons.prepareToBrowse()
        guard let first = CopySelection.first(in: icons) else { return }
        dismissPreviews()
        let browser = CopyBrowser(icons: icons, selection: first, screen: screen, previews: previews) { [weak self] item, screen in
            guard let self else { return }
            self.activateItem(item, GeneralPreference.openOnClickedDisplay.value(in: self.defaults) ? screen : nil)
        }
        panels.browser = browser
        browser.show()
    }

    /// Number the saved slots, not the strip: the strip omits invalid pins and adds running apps.
    func activatePin(at index: Int, on id: CGDirectDisplayID) {
        guard ShortcutConstants.pinCodes.indices.contains(index), panels.pinSets.canSwitch,
              !changingScreens, !copiesHidden, id != 0, let window = windows[id], window.displayID == id,
              let screen = connectedScreens().first(where: { ScreenGeometry.displayID($0) == id }) else { return }
        let key = displayKey(screen)
        let display = DisplayPreferences.load(for: key, defaults: defaults)
        guard display.isEnabled, profiles[id]?.key == key, profiles[id]?.preferences.pinSetID == display.pinSetID,
              let pins = panels.pinSets.effective(for: display)?.applications, pins.indices.contains(index) else { return }
        let target = pins[index]
        guard let item = window.items.first(where: { $0.pin == target }), item.kind == .app, !item.runningOnly,
              item.id == target.application.identifier, item.url == target.url, item.installationCurrent else { return }
        dismissPreviews()
        activateItem(item, GeneralPreference.openOnClickedDisplay.value(in: defaults) ? screen : nil)
    }

    func routeHover(_ hover: DockHover, from source: DockWindow? = nil) {
        guard panels.organizer == nil, panels.browser == nil, !privacy.presentationProtected, panels.dragWindows?.active != true,
              previews?.isChoosing != true, !MouseShortcuts.waitingForChoice else { return }
        // 系统 Dock 被底图盖住后，AX 仍会在指针离开图标时重报选中项。
        // 仅在实际覆盖期间忽略底下的事件，不能让它接管或关闭副本的预览。
        if source == nil, let covered = cover.coveredDisplay, covered == realDock.dockDisplay { return }
        if source == nil, let native = realDock.dockDisplay, yieldedDisplays.contains(native) { return }
        switch hover {
        case .app(let target), .folder(_, let target):
            let id = ScreenGeometry.displayID(target.screen)
            guard !yieldedDisplays.contains(id) else { return }
            if let hoverSource, hoverSource !== source { dismissPreviews() }
            hoverSource = source
            hoverDisplay = id
        case .other: break    // A tracking menu can still own its preview.
        case .away:
            // A panel can outlive the pointer's departure from the icon.
            guard hoverSource === source else { return }
        }
        onHover?(hover)
    }

    private func dismissPreviews() {
        hoverSource = nil
        hoverDisplay = nil
        if let onDismissPreviews { onDismissPreviews() }
        else { onHover?(.other) }
    }

    private func removeCopy(_ id: CGDirectDisplayID) {
        guard let window = windows.removeValue(forKey: id) else { return }
        if window.iconLayout != nil { objectWillChange.send() }
        badgeGeneration &+= 1
        window.retireBadges()
        panels.dragWindows?.removed(window)
        window.onHover = nil
        window.onIconClick = nil
        window.onChooseWindow = nil
        window.resetHover()
        if let icons = (window.contentView as? DockRootView)?.icons {
            icons.retireTileMenu()
            icons.mouseShortcuts.cancel()
        }
        if hoverSource === window { dismissPreviews() }
        // 不让 AppKit 的退场动画在原生全屏上继续保留上一代副本。
        if yieldedDisplays.contains(id) { window.animationBehavior = .none }
        window.orderOut(nil)
        window.close()
    }

    /// Recreates every copy from scratch (menu: Refresh Dock).
    func rebuildWindows() {
        cover.reset()
        for id in windows.keys { removeCopy(id) }
        reconcileWindows()
    }

    /// One copy per target display: copies of displays that are still there are kept,
    /// new displays get one, displays that are gone (or now show the real Dock) lose theirs.
    func reconcileWindows() {
        applyDockSnapshot(DockSettings.load())
        updateAutohideTimer()
    }

    func applyDockSnapshot(_ system: DockSettings, items: [DockItem]? = nil) {
        settings = system
        itemsByGroup.removeAll(keepingCapacity: true)
        if let items { itemsByGroup[panels.pinSets.active?.id] = items }
        refreshDisplayPreferences()
    }

    private func syncMirrors(refreshExisting: Bool) {
        let screens = connectedScreens()
        let detected = screens.first { ScreenGeometry.displayID($0) == realDock.dockDisplay }
        let native = detected ?? screens.first
        fallbackDisplay = detected == nil ? native.map(ScreenGeometry.displayID) : nil
        var wanted = Self.mirrorTargets(connected: screens.map(ScreenGeometry.displayID),
                                        native: realDock.dockDisplay, covered: cover.coveredDisplay,
                                        enabled: Set(profiles.keys))
        wanted.subtract(yieldedDisplays)
        // No overlap copy on the native desktop, even with a stale backdrop or mirrored output.
        for screen in screens where screen.frame == native?.frame {
            let id = ScreenGeometry.displayID(screen)
            if profiles[id]?.preferences.hideOnOverlap == true { wanted.remove(id) }
        }
        for id in windows.keys where !wanted.contains(id) { removeCopy(id) }
        for screen in screens {
            let id = ScreenGeometry.displayID(screen)
            guard wanted.contains(id) else { continue }
            let isNew = windows[id] == nil
            if isNew {
                let window = DockWindow(panels: panels, mouseLocation: mouseLocation)
                window.revealScreens = { [weak self, weak window] in
                    guard let self, let window, !self.changingScreens, !self.copiesHidden,
                          self.windows[id] === window, self.realDock.dockDisplay != id else { return [] }
                    let screens = self.connectedScreens()
                    guard let source = screens.first(where: { ScreenGeometry.displayID($0) == id }),
                          self.displayKey(source) == self.profiles[id]?.key else { return [] }
                    return screens
                }
                window.settingsDisplayKey = { [weak self, weak window] in
                    guard let window else { return nil }
                    return self?.settingsKey(for: window)
                }
                window.allowsShelf = { [weak self, weak window] folder in
                    guard let window else { return false }
                    return self?.allowsShelf(folder, on: window) == true
                }
                window.onRevealChange = { [weak self] in self?.objectWillChange.send() }
                window.onPlacementChange = { [weak self, weak window] in
                    if self?.hoverSource === window { self?.dismissPreviews() }
                }
                window.holdsPreview = { [weak self, weak window] in
                    guard let self, let window, self.hoverSource === window else { return false }
                    return self.previews?.holdsShelfOpen == true || self.folderPreviews?.holdsShelfOpen == true
                }
                window.onHover = { [weak self, weak window] target in
                    guard let self, let window, self.windows[id] === window else { return }
                    self.routeHover(target, from: window)
                }
                window.onIconClick = { [weak self] in
                    self?.panels.organizer?.dismiss()
                    self?.panels.browser?.dismiss()
                    self?.dismissPreviews()
                }
                window.onChooseWindow = { [weak self, weak window] item, target, fallback in
                    guard let self, let window, self.windows[id] === window, !self.changingScreens else { return true }
                    self.dismissPreviews()
                    self.hoverSource = window
                    return self.previews?.chooseWindow(for: item, at: target, fallback: fallback) ?? false
                }
                windows[id] = window
            }
            if isNew || refreshExisting, let window = windows[id] {
                updateBadges(on: id)
                layout(window, on: screen)
                present(window)
            }
        }
        // A slider may update the layout many times per second. Sample only on a state change or timer tick.
        updateWindowSampling()
    }

    /// 菜单弹出和执行时都验证副本归属。不能仅凭可复用的显示器编号或同名屏幕定位。
    private func settingsKey(for window: DockWindow) -> String? {
        let id = window.displayID
        guard id != 0, !changingScreens, !copiesHidden, !defaults.presentationProtected,
              windows[id] === window, let key = profiles[id]?.key, UUID(uuidString: key) != nil,
              CGDisplayIsOnline(id) != 0, CGDisplayIsActive(id) != 0, CGDisplayIsInMirrorSet(id) == 0 else { return nil }
        let matches = connectedScreens().filter { ScreenGeometry.displayID($0) == id || displayKey($0) == key }
        guard matches.count == 1, let screen = matches.first, ScreenGeometry.displayID(screen) == id,
              displayKey(screen) == key, window.iconLayout?.screenFrame == screen.frame else { return nil }
        return key
    }

    private enum LayoutChange { case all, sample, pins, display }

    private func layoutWindows(change: LayoutChange = .all) {
        for screen in connectedScreens() {
            guard let window = windows[ScreenGeometry.displayID(screen)] else { continue }
            layout(window, on: screen, change: change)
        }
    }

    private func layout(_ window: DockWindow, on screen: NSScreen, change: LayoutChange = .all) {
        let id = ScreenGeometry.displayID(screen)
        guard let profile = profiles[id] else { return }
        let group = panels.pinSets.effective(for: profile.preferences)
        window.displayedPinSet = group?.id
        let items = modelItems(for: group)
        let copy = DockModel.contents(items, on: profile.key, mode: profile.preferences.runningItems,
                                      sample: windowSample.latest, hiddenRunningIDs: profile.preferences.hiddenRunningIDs,
                                      recentApps: profile.preferences.recentApps)
        window.updateWindowCounts(style.appearance.showsWindowCounts ? copy.counts : [:])
        // A digit change must not rebuild the layer tree or cancel an in-progress hover or gesture.
        // A global switch must likewise leave a copy with unchanged pins alone.
        let projected = DockModel.addingShelf(shelf, to: copy.items,
            visible: shelf.enabled && privacy.policy().allowsPanel(on: profile.key), effectiveID: group?.id)
        let replaced = window.items != projected
        guard change == .all || change == .display || replaced else { return }
        // 启动或退出时，应用也可能从可见区转入已隐藏的运行区或最近区。
        let hidesSection = profile.preferences.runningItems == .hidden || profile.preferences.recentApps == .hidden
        if change == .pins || (replaced && (change == .display || hidesSection)) {
            resetStripHover(in: window)
        }
        let previous = window.iconLayout
        window.update(items: projected, settings: profile.preferences.applying(to: settings), on: screen,
                      centerTiles: cover.coveredDisplay == id, style: profile.preferences.resolvedStyle(style),
                      hideOnOverlap: profile.preferences.hideOnOverlap, resizingIcons: change == .display)
        if hoverSource === window, replaced || previous != window.iconLayout,
           previous?.overflows == true || window.iconLayout?.overflows == true {
            dismissPreviews()
        }
        if window.iconLayout != previous { objectWillChange.send() }
    }

    /// 只读最终条目已布局的副本。未创建、换屏中或几何尚未同步时不提供估计值。
    func iconLayout(for display: DisplayChoice) -> DockWindow.IconLayout? {
        guard !changingScreens, let id = profiles.first(where: { $0.value.key == display.id })?.key,
              let layout = windows[id]?.iconLayout, layout.screenFrame == display.frame else { return nil }
        return layout
    }

    var hasVisibleCopies: Bool { windows.values.contains { $0.copyStatus == .shown } }

    /// 同屏副本即使已经显示，也不能用普通副本的延迟覆盖原行为。
    func sharesSystemDock(_ display: DisplayChoice) -> Bool {
        guard let id = fallbackDisplay ?? realDock.dockDisplay else { return false }
        return profiles[id]?.key == display.id
    }

    /// 只读当前选择与上次实际决策。换屏尚未完成、键冲突或窗口未就绪时，不借用别屏的状态。
    func copyStatus(for display: DisplayChoice) -> CopyStatus {
        guard !privacy.presentationProtected, !changingScreens, !display.id.isEmpty else { return .unknown }
        let matches = connectedScreens().filter { displayKey($0) == display.id }
        guard matches.count == 1, let screen = matches.first, screen.frame == display.frame else { return .unknown }
        let id = ScreenGeometry.displayID(screen)
        if copiesHidden { return .hiddenAll }
        if disabledDisplays[id] == display.id { return .disabled }
        guard profiles[id]?.key == display.id else { return .unknown }
        if let window = windows[id] {
            guard window.iconLayout?.screenFrame == display.frame else { return .unknown }
            return window.copyStatus
        }
        if id == fallbackDisplay { return .fallback }
        if yieldedDisplays.contains(id), id != realDock.dockDisplay || coverUnavailable == .nativeFullScreen {
            return .nativeFullScreen
        }
        guard id == realDock.dockDisplay else { return .unknown }
        if let coverStatus, coverStatus.id == id, coverStatus.key == display.id { return coverStatus.status }
        return coverUnavailable
    }

    func retryCover(for display: DisplayChoice) {
        guard copyStatus(for: display) == .retry, let region = coverRequest().region,
              region.displayKey == display.id else { return }
        cover.retry(region)
    }

    func reservations() -> [DockReservation] {
        windows.values.compactMap { $0.reservation }
    }

    // Do not correlate a restricted folder's presence with a named display or an item count.
    var hasScopedFolders: Bool { shelf.folders.contains { $0.scope != .all } }

    func diagnostics() -> [String] {
        if hasScopedFolders { return ["Dock copies: \(windows.count)", cover.diagnostics] }
        return windows.keys.sorted().compactMap { windows[$0]?.diagnostics } + [cover.diagnostics]
    }

    private func updateAutohideTimer() {
        // Always running: it also lets clicks through the copies above their shelf.
        guard autohideTimer == nil else { return }
        let t = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let mouse = self.mouseLocation()
                self.windows.values.forEach {
                    if !self.changingScreens { $0.autohideTick(mouse: mouse) }
                    $0.pointerTick(mouse: mouse)
                }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        autohideTimer = t
    }

}
