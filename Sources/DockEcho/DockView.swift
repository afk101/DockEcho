import AppKit
import QuartzCore
import struct SwiftUI.RoundedRectangle

/// All dimensions derived from the Dock settings.
struct DockMetrics {
    let settings: DockSettings

    var orientation: DockOrientation { settings.orientation }
    var base: CGFloat { settings.tileSize }
    var maxScale: CGFloat { settings.maxScale }
    var spacing: CGFloat { settings.iconSpacing.gap(for: base) }
    var hPad: CGFloat { base * 0.27 }
    var shelfThickness: CGFloat { base * 1.42 }
    var iconEdge: CGFloat { base * 0.27 }
    var dotEdge: CGFloat { base * 0.08 }
    var dotDiameter: CGFloat { max(3, base * 0.085) }
    var ringDiameter: CGFloat { max(RunningAppMark.minimumRing, ceil(dotDiameter)) }
    var ringStroke: CGFloat { ringDiameter * RunningAppMark.strokeFraction }
    // 16 点图标与底板外沿之间只有 4.32 点，圆环向外靠，不挤压图标。
    var ringEdge: CGFloat { min(floor(iconEdge - ringDiameter), (dotEdge + (dotDiameter - ringDiameter) / 2).rounded()) }
    var markLength: CGFloat { base * ActiveAppMark.lengthFraction }
    var overhang: CGFloat { base * (maxScale - 1) }
    var bounceRoom: CGFloat { base * 0.5 }
    var labelRoom: CGFloat { orientation == .bottom ? 40 : 230 }
    var headroom: CGFloat { base * (maxScale > 1 ? 2 : 0.5) }
    var thickness: CGFloat { shelfThickness + overhang + bounceRoom + labelRoom }
    var cornerRadius: CGFloat { min(24, max(8, base * 0.35)) }
    private var separatorWidth: CGFloat { max(8, base * 0.2) }

    /// 分隔占用两个应用之间的留白，不扩大任一图标的命中区。页首不预留空间。
    func pinGap(before item: DockItem, at index: Int) -> CGFloat {
        index > 0 && item.startsPinSection ? separatorWidth + spacing : 0
    }

    func width(of item: DockItem) -> CGFloat {
        switch item.kind {
        case .separator: return separatorWidth
        case .spacer: return base * 0.5
        default: return base
        }
    }

    func baseLayout(_ items: [DockItem]) -> (centers: [CGFloat], total: CGFloat) {
        var centers: [CGFloat] = []
        let total = shelfLength(items) { centers.append($0) }
        return (centers, total)
    }

    /// 拟合及边缘检测只需要总长，不必为每个候选尺寸分配一组中心点。
    func shelfLength(_ items: [DockItem], center: (CGFloat) -> Void = { _ in }) -> CGFloat {
        let gap = spacing
        var x = hPad
        for (i, item) in items.enumerated() {
            x += pinGap(before: item, at: i)
            let w = width(of: item)
            center(x + w / 2)
            x += w + gap
        }
        return items.isEmpty ? hPad * 2 : x - gap + hPad
    }

    func windowLength(_ items: [DockItem]) -> CGFloat {
        shelfLength(items) + headroom * 2
    }

    /// 长栏只压缩两端留白；底板、首格和悬停命中共享同一主轴原点。
    func start(of total: CGFloat, in length: CGFloat) -> CGFloat {
        let spare = length - total
        return spare < 0 ? spare / 2 : settings.alignment.offset(in: spare)
    }

    func shelf(in bounds: NSRect, items: [DockItem], fillsEdge: Bool = false) -> NSRect {
        let length = orientation.length(of: bounds)
        let total = fillsEdge ? length : min(length, shelfLength(items))
        return orientation.strip(in: bounds, start: start(of: total, in: length), length: total,
                                 distance: 0, thickness: shelfThickness)
    }

    func overflows(_ items: [DockItem], available: CGFloat) -> Bool {
        // 逐格相加的舍入误差不算溢出。例如 73 个 16 点宽松图标恰好占 1384 点。
        shelfLength(items) - available > available.ulp * CGFloat(items.count + 1)
    }

    /// Shrinks the icons when the Dock does not fit on the screen (like the real Dock).
    static func fitted(_ settings: DockSettings, items: [DockItem], available: CGFloat) -> DockSettings {
        var s = settings
        while s.tileSize > DisplayPreferenceConstants.preferredFitLimit {
            if DockMetrics(settings: s).shelfLength(items) + DisplayPreferenceConstants.fitReserve <= available { return s }
            s.tileSize -= DisplayPreferenceConstants.fitStep
        }
        // 到达旧下限后不再预留放大空间。只有底板本身仍超长才继续逐点缩小。
        let minimum = DisplayPreferenceConstants.iconSizes.lowerBound
        while s.tileSize > minimum, DockMetrics(settings: s).overflows(items, available: available) {
            s.tileSize = max(minimum, s.tileSize - DisplayPreferenceConstants.fineFitStep)
        }
        return s
    }
}

/// Transparent view that shows the icons. Every icon is a Core Animation layer: moving
/// or scaling it only updates its frame (composited on the GPU), so the magnification
/// stays smooth. Works for the three orientations (bottom, left, right).
final class IconsView: NSView, NSMenuDelegate {
    private(set) var metrics = DockMetrics(settings: DockSettings())
    private(set) var items: [DockItem] = []
    let pageControls = DockPageControls()
    private(set) var pages = DockPages([], metrics: DockMetrics(settings: DockSettings()), available: 0)
    private(set) var page = 0
    var pageRange: Range<Int> { pages.usesMore ? 0..<0 : pages.ranges[page] }
    private var pageTiles = [DockItem]()
    private var generation = 0
    private var dragSequence: Int?
    private var retiredDrag: Int?
    let appShortcuts = AppShortcutMenu()
    var projectHistory = ProjectHistory.current
    var projectReceiver = ProjectReceiver()
    let mouseShortcuts = MouseShortcuts()
    var defaults: UserDefaults {
        get { panels.defaults }
        set { panels = DockPanels(defaults: newValue) }
    }
    var panels = DockPanels(defaults: .standard) {
        didSet {
            mouseShortcuts.defaults = defaults
            appShortcuts.defaults = defaults
            observeIconPreferences()
        }
    }
    var trashIsFull = FinderTrash.isFull
    var frontmostApplication = { NSWorkspace.shared.frontmostApplication }
    var runningApplications = NSRunningApplication.runningApplications(withBundleIdentifier:)

    private var badges: [String: IconBadge] = [:]
    private(set) var windowCounts: [String: Int] = [:]
    private var countLayers: [Int: CALayer] = [:]
    private var centerTiles = false
    private var style = DockStyle()

    // Layers
    private var tileLayers: [CALayer?] = []     // icon (or separator line) per item
    private var pinLines: [Int: CALayer] = [:]
    private var dotLayers: [CALayer?] = []      // "running" indicator per item
    private var dotColor: CGColor?
    private var activeMark = ActiveAppMark.dot
    private var runningMark = RunningAppMark.original
    private var markedIndex: Int?
    private var markObserver: NSObjectProtocol?
    private let tipBox = CALayer()
    private let tipText = CATextLayer()
    private let tipDwell = HoverNameDwell()
    private var tipMode = HoverNameMode.original
    private var trackingTip = false
    private weak var previewPanel: NSWindow?
    var tipArea: NSRect?
    private var tipIndex: Int?
    private var tipSize = CGSize.zero

    // State
    private var rects: [NSRect] = []
    private var hoverPoint: NSPoint?
    var hovering: Bool { hoverPoint != nil }
    private var hoverAmount: CGFloat = 0        // 0...1, eased on enter/exit
    private var lastMain: CGFloat = 0           // cursor position along the dock axis
    private weak var trackingMenu: NSMenu?
    private weak var pendingPin: CopyPinMenu?
    private weak var pendingSwap: CopyPinSwapMenu?
    private weak var pendingOrder: NSMenuItem?
    private weak var pendingSettings: NSMenuItem?
    private var copyRetired = false
    private weak var tileMenu: NSMenu?
    private var moreIsCurrent: (() -> Bool)?
    private var dropIndex: Int?
    var holdsShelfOpen: Bool {
        organizer != nil || trackingMenu != nil || dropIndex != nil || (pages.overflows && (dragSequence != nil || mouseShortcuts.isPressed))
    }
    private var dropIdentity: FileDragID?
    private var dropApplication: ApplicationTarget?
    private var dropFolder: ShelfCopyDrop?
    private var shelfCopy: ShelfCopyPanel?
    var presentShelfCopy: (ShelfCopyPanel, NSScreen) -> Void = { $0.present(on: $1) }
    var fileTray: FileTray { panels.fileTray }
    private var bounceStart: [String: Date] = [:]
    private var bounceObserver: NSObjectProtocol?
    private let driver = FrameDriver()

    /// The item under the pointer (nil when none), its drawn rect for placement, and its hover area for tracking.
    var onHoverItem: ((DockItem?, NSRect, NSRect) -> Void)?
    var onPress: (() -> Void)?
    var toolPanel: ToolPanel { panels.tools }
    private var reportedIndex: Int?
    private var reportedArea = NSRect.zero

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
        NotificationCenter.default.addObserver(self, selector: #selector(trayChanged(_:)),
                                               name: FileTrayConstants.itemsChanged, object: nil)
        wantsLayer = true
        layer?.masksToBounds = false

        updateTipBackground()
        tipBox.cornerRadius = HoverNameStyle.radius
        tipBox.zPosition = 100
        tipBox.opacity = 0
        tipText.font = NSFont.systemFont(ofSize: HoverNameStyle.fontSize)
        tipText.fontSize = HoverNameStyle.fontSize
        tipText.foregroundColor = NSColor.white.cgColor
        tipText.alignmentMode = .center
        tipBox.addSublayer(tipText)
        layer?.addSublayer(tipBox)

        driver.view = self
        driver.onFrame = { [weak self] dt in self?.step(dt: dt) ?? false }

        observeIconPreferences()
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didDeactivateApplicationNotification,
                     NSWorkspace.didHideApplicationNotification, NSWorkspace.didUnhideApplicationNotification,
                     NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            workspace.addObserver(self, selector: #selector(updateActiveApp(_:)), name: name, object: nil)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(updateActiveApp(_:)),
                                               name: NSColor.systemColorsDidChangeNotification, object: nil)

        bounceObserver = NotificationCenter.default.addObserver(forName: .dockBounce, object: nil, queue: .main) { [weak self] note in
            guard let self, let id = note.object as? String,
                  self.browser == nil, self.organizer == nil, self.metrics.settings.launchAnimation,
                  self.pageTiles.contains(where: { $0.id == id }) else { return }
            self.bounceStart[id] = Date()
            self.driver.start()
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    deinit {
        if let o = bounceObserver { NotificationCenter.default.removeObserver(o) }
        if let markObserver { NotificationCenter.default.removeObserver(markObserver) }
        driver.stop()
    }

    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Configuration

    func suspendTipAndPaging() {
        shelfCopy?.close()
        pendingOrder = nil
        organizer?.dismiss()
        pendingSettings = nil
        guard pages.overflows else { suspendTip(); return }
        retireInteraction()
        resetHover()
    }

    func placementWillChange() {
        shelfCopy?.close()
        // 布局改变后，不把同一拖动序列重新分派给移到原位置下方的项目。
        if let dragSequence { retiredDrag = dragSequence }
        resetHover()
    }

    /// 分页时图标已缩到下限。只要当前页和页数没变，页首及其他页的装饰只更新缓存。
    func cacheHiddenSeparators(for group: PinSet, available: CGFloat) -> Bool {
        guard pages.overflows else { return false }
        var next = items
        guard DockModel.syncPinSeparators(in: &next, for: group) else { return true }
        let visible = pageRange.dropFirst()
        guard items[visible] == next[visible] else { return false }
        let updated = DockPages(next, metrics: metrics, available: available)
        guard updated.ranges.count == pages.ranges.count,
              updated.usesMore || updated.ranges[page] == pageRange else { return false }
        items = next
        pages = updated
        pageTiles = Array(items[pageRange])
        return true
    }

    private func retireInteraction(willPage: Bool = false) {
        organizer?.invalidate()
        suspendTip()
        generation &+= 1
        pendingPin?.retire()
        resetTileMenu()
        mouseShortcuts.cancel()
        if let dock = window as? DockWindow { panels.dragWindows?.removed(dock) }
        if let dragSequence, pages.overflows || willPage { retiredDrag = dragSequence }
        dragSequence = nil
        highlightDrop(nil)
    }

    func configure(items newItems: [DockItem], settings: DockSettings, centerTiles: Bool = false,
                   style: DockStyle = DockStyle(), available: CGFloat = .greatestFiniteMagnitude) {
        let nextMetrics = DockMetrics(settings: settings)
        let nextPages = DockPages(newItems, metrics: nextMetrics, available: available)
        // A disappearing folder may move an app or the Trash under an existing drag.
        if let dragSequence {
            let oldLines = items.indices.filter { items[$0].startsPinSection }
            let newLines = newItems.indices.filter { newItems[$0].startsPinSection }
            if oldLines != newLines || items.compactMap(\.shelf) != newItems.compactMap(\.shelf) {
                retiredDrag = dragSequence
            }
        }
        retireInteraction(willPage: nextPages.overflows)
        self.centerTiles = centerTiles
        self.style = style
        updateTipBackground()
        if style.reduceMotion {
            hoverAmount = 0
            bounceStart.removeAll()
        }
        metrics = nextMetrics
        items = newItems
        pages = nextPages
        page = pages.overflows ? min(page, max(0, pages.ranges.count - 1)) : 0
        renderPage()
    }

    private var canNavigate: Bool {
        !copyRetired && !holdsShelfOpen && panels.dragWindows?.active != true
    }

    func revealForBrowsing(_ index: Int) {
        guard !pageRange.contains(index), let next = pages.ranges.firstIndex(where: { $0.contains(index) }) else { return }
        turnPage(to: next, browsing: true)
    }

    func turnPage(to next: Int, browsing: Bool = false) {
        guard next != page, pages.ranges.indices.contains(next) else { return }
        organizer?.dismiss()
        guard canNavigate else { return }
        let previous = generation
        if !browsing {
            browser?.dismiss()
            onPress?()
        }
        reportHover(nil)
        guard generation == previous, canNavigate else { return }
        retireInteraction()
        driver.stop()
        hoverAmount = 0
        bounceStart.removeAll()
        page = next
        renderPage()
    }

    private func renderPage() {
        pageTiles = pageRange == items.indices ? items : Array(items[pageRange])
        tipIndex = nil
        tipText.string = nil
        // Do not publish an old local point while the window and its subviews change size.
        // Keep the last reported index so a pointer now outside can still send .away.
        hoverPoint = nil
        reportedArea = .zero
        bounceStart = bounceStart.filter { id, _ in pageTiles.contains { $0.id == id && !$0.isRunning } }
        layer?.masksToBounds = pages.overflows
        pageControls.configure(self)
        rebuildLayers()
        relayout()
        if !bounceStart.isEmpty { driver.start() }
    }

    /// 倍数只改变峰值位图和窗口留白。保留图层、点击和正在进行的动画；
    /// 窗口调整完毕后由 resumeHover 用当前屏幕坐标重算命中，不发布旧区域。
    func updateMagnification(_ settings: DockSettings) {
        let oldScale = metrics.maxScale
        metrics = DockMetrics(settings: settings)
        guard oldScale != metrics.maxScale else { return }
        organizer?.dismiss()
        hoverPoint = nil
        reportedArea = .zero
        suspendTip()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, item) in items.enumerated() where item.isTile {
            if let icon = tileLayers[i] { setImage(of: icon, for: item) }
            if countLayers[i] != nil { updateCountLayer(at: i) }
        }
        CATransaction.commit()
        relayout()
    }

    func resetHover() {
        hoverPoint = nil
        reportHover(nil)
        hoverAmount = 0
        suspendTip()
        driver.stop()
        relayout()
    }

    var organizer: PinOrganizer? { panels.organizer?.icons === self ? panels.organizer : nil }
    var browser: CopyBrowser? { panels.browser?.icons === self ? panels.browser : nil }
    var increasedContrast: Bool { style.increaseContrast }

    func prepareToBrowse() {
        mouseShortcuts.interrupt()
        bounceStart.removeAll()
        resetHover()
    }

    /// rects 按底栏从左到右、侧栏从上到下排列。用实际绘制区域，不用更宽的鼠标命中区。
    func visibleAppFrame(at index: Int) -> NSRect? {
        guard pageRange.contains(index), items[index].kind == .app, rects.indices.contains(index),
              let tile = tileLayers[index], tile.contents != nil, !tile.isHidden,
              !rects[index].isEmpty, visibleRect.contains(rects[index]), let window else { return nil }
        return window.convertToScreen(convert(rects[index], to: nil))
    }

    /// Swap only the changed icon bitmaps; keep hover, magnification and bounce intact.
    func updateBadges(_ values: [String: String], mode: NotificationBadgeMode = .number,
                      includeSystemDots: Bool = NotificationBadgeMode.defaultIncludeSystemDots) {
        // 系统源同时提供路径和应用标识。只要有路径，就不能回退到可能属于另一个安装的标识。
        let labels = defaults.presentationProtected || mode == .hidden ? [:] : values
        let paths = labels.filter { $0.key.hasPrefix("/") }
        let marks = (paths.isEmpty ? labels : paths).compactMapValues {
            mode.badge(for: $0, includeSystemDots: includeSystemDots)
        }
        guard marks != badges else { return }
        let old = badges
        badges = marks
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, item) in items.enumerated() where notification(for: item, in: old) != notification(for: item, in: marks) {
            if let icon = tileLayers[i] { setImage(of: icon, for: item) }
        }
        CATransaction.commit()
    }

    private func notification(for item: DockItem, in marks: [String: IconBadge]) -> IconBadge? {
        guard item.kind == .app, !marks.isEmpty else { return nil }
        if let exact = marks[item.url.standardizedFileURL.path] { return exact }
        // 兼容仅有标识的旧输入，但不猜测自选固定项或同标识的多个安装。
        guard item.pin == nil, let mark = marks[item.id],
              !items.contains(where: { $0.kind == .app && $0.id == item.id && $0.url != item.url }) else { return nil }
        return mark
    }

    func updateWindowCounts(_ values: [String: Int]) {
        let counts = defaults.presentationProtected ? [:] : values
        guard counts != windowCounts else { return }
        let previous = windowCounts
        windowCounts = counts
        guard style.appearance.showsWindowCounts else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (index, item) in items.enumerated() where previous[item.markKey] != counts[item.markKey] {
            updateCountLayer(at: index)
        }
        CATransaction.commit()
    }

    private func updateCountLayer(at index: Int) {
        countLayers.removeValue(forKey: index)?.removeFromSuperlayer()
        let item = items[index]
        guard style.appearance.showsWindowCounts, item.kind == .app, item.isRunning,
              let count = windowCounts[item.markKey], let icon = tileLayers[index] else { return }
        let pixels = (metrics.base * metrics.maxScale * icon.contentsScale).rounded()
        guard let image = WindowCountBadge.image(count: count, pixels: pixels) else { return }
        let label = CALayer()
        label.contents = image
        label.contentsScale = icon.contentsScale
        label.frame = icon.bounds
        icon.addSublayer(label)
        countLayers[index] = label
    }

    @objc private func trayChanged(_ note: Notification) {
        guard let index = items.firstIndex(where: { $0.kind == .fileTray }),
              note.object as? FileTrayStore === fileTray.tray.store,
              let icon = tileLayers[index] else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        setImage(of: icon, for: items[index])
        CATransaction.commit()
    }

    private func setImage(of layer: CALayer, for item: DockItem) {
        var badge = notification(for: item, in: badges)
        if item.kind == .fileTray, !defaults.presentationProtected, !fileTray.tray.store.items.isEmpty {
            badge = .number(String(fileTray.tray.store.items.count))
        }
        layer.contents = IconCache.raster(for: item, points: metrics.base * metrics.maxScale,
                                          scale: layer.contentsScale, mark: badge)
    }

    private var preferredMarks: (ActiveAppMark, RunningAppMark) {
        guard metrics.settings.showIndicators, !defaults.presentationProtected else { return (.dot, .original) }
        return (ActiveAppMark.load(defaults: defaults), RunningAppMark.load(defaults: defaults))
    }

    private func observeIconPreferences() {
        let center = NotificationCenter.default
        if let markObserver { center.removeObserver(markObserver) }
        markObserver = center.addObserver(forName: UserDefaults.didChangeNotification, object: defaults,
                                           queue: .main) { [weak self] _ in
            guard let self else { return }
            if !self.badges.isEmpty && self.defaults.presentationProtected { self.updateBadges([:]) }
            if self.preferredMarks != (self.activeMark, self.runningMark) { self.updateActiveApp() }
            self.refreshTipMode()
            if let pending = self.pendingOrder?.representedObject as? PinSetStore.CopyPinOrder,
               self.pinOrder() != pending { self.pendingOrder = nil }
            self.organizer?.checkPreferences()
            if self.dropFolder?.permitted(in: self.defaults) == false {
                self.retiredDrag = self.dragSequence
                self.highlightDrop(nil)
            }
        }
        updateActiveApp()
        refreshTipMode()
    }

    /// 只在当前副本的图标中找前台应用。运行点可能来自同标识的其他安装，不能只核对 ID。
    private func frontmostIndex() -> Int? {
        guard activeMark != .dot, !items.isEmpty, let app = frontmostApplication(), !app.isHidden else { return nil }
        return items[pageRange].firstIndex {
            $0.kind == .app && $0.isRunning && MouseWindow.matches(app, $0) &&
                $0.matchesPin(app.bundleURL, identifier: app.bundleIdentifier)
        }
    }

    /// 通知可能排队。重读实际键盘目标和受影响应用的当前进程，只改已有运行点，不打断悬停和拖放。
    @objc private func updateActiveApp(_ notification: Notification? = nil) {
        let old = markedIndex
        let previous = runningMark
        (activeMark, runningMark) = preferredMarks
        markedIndex = frontmostIndex()
        let refreshDots = previous != runningMark || runningMark == .hollowWhenHidden
        guard refreshDots || old != nil || markedIndex != nil else { return }
        let app = notification?.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        let changedID = previous == runningMark ? app?.bundleIdentifier : nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            for i in pageRange {
                let item = items[i]
                guard let dot = dotLayers[i], !dot.isHidden, item.kind == .app,
                      i == old || i == markedIndex || (refreshDots && (changedID == nil || changedID == item.id))
                else { continue }
                let hollow = i != markedIndex && runningMark == .hollowWhenHidden
                    && item.isHidden(in: runningApplications(item.id))
                dot.borderWidth = hollow ? metrics.ringStroke : 0
                applyIndicatorInk(to: dot, at: i)
                layoutDot(at: i)
            }
        }
        CATransaction.commit()
        guard old != nil || markedIndex != nil else { return }
        setAccessibilityRole(.group)
        setAccessibilityLabel(markedIndex.map { "\(ActiveAppMark.title)：\(items[$0].name)" })
        setAccessibilityElement(markedIndex != nil)
    }

    private func applyIndicatorInk(to dot: CALayer, at index: Int) {
        let accent = index == markedIndex && activeMark == .accentLine
        dot.backgroundColor = dot.borderWidth > 0 ? nil : (accent ? NSColor.controlAccentColor.cgColor : dotColor)
        dot.borderColor = dot.borderWidth > 0 ? dotColor : nil
    }

    private func rebuildLayers() {
        tileLayers.forEach { $0?.removeFromSuperlayer() }
        dotLayers.forEach { $0?.removeFromSuperlayer() }
        pinLines.values.forEach { $0.removeFromSuperlayer() }
        pinLines.removeAll(keepingCapacity: true)
        tileLayers = []
        dotLayers = []
        countLayers.removeAll(keepingCapacity: true)

        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2

        for (i, item) in items.enumerated() {
            guard pageRange.contains(i) else {
                tileLayers.append(nil)
                dotLayers.append(nil)
                continue
            }
            switch item.kind {
            case .separator:
                let line = CALayer()
                layer?.insertSublayer(line, below: tipBox)
                tileLayers.append(line)
                dotLayers.append(nil)
            case .spacer:
                tileLayers.append(nil)
                dotLayers.append(nil)
            case .app, .folder, .launchGroups, .windowPins, .fileTray, .trash:
                if item.startsPinSection && i != pageRange.lowerBound {
                    let line = CALayer()
                    layer?.insertSublayer(line, below: tipBox)
                    pinLines[i] = line
                }
                let icon = CALayer()
                icon.contentsGravity = .resize
                icon.minificationFilter = .trilinear
                icon.magnificationFilter = .linear
                icon.contentsScale = scale
                setImage(of: icon, for: item)
                layer?.insertSublayer(icon, below: tipBox)
                tileLayers.append(icon)
                updateCountLayer(at: tileLayers.count - 1)

                let dot = CALayer()
                dot.contentsScale = scale
                dot.isHidden = !(item.isRunning && metrics.settings.showIndicators)
                layer?.insertSublayer(dot, below: tipBox)
                dotLayers.append(dot)
            }
        }
        tipText.contentsScale = scale
        updateIndicatorInk()
        updateActiveApp()
    }

    private func updateTipBackground() {
        let solid = style.reduceTransparency || style.increaseContrast
        tipBox.backgroundColor = NSColor(white: HoverNameStyle.white, alpha: solid ? 1 : HoverNameStyle.opacity).cgColor
    }

    func updateShelfStyle(_ next: DockStyle) {
        var previous = style
        // 仅切换底板投影时，连键盘浏览的焦点框也保留原样。
        previous.shelfShadow = next.shelfShadow
        style = next
        guard previous != next else { return }
        browser?.refresh()
        if previous.increaseContrast != next.increaseContrast { pageControls.configure(self) }
        if previous.reduceTransparency != next.reduceTransparency || previous.increaseContrast != next.increaseContrast {
            updateTipBackground()
        }
        if previous.appearance.theme != next.appearance.theme || previous.usesSolidShelf != next.usesSolidShelf {
            updateIndicatorInk()
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if style.usesSolidShelf && style.appearance.theme == .system { updateIndicatorInk() }
    }

    /// 系统主题下，原材质为深色 HUD，实色则可能是浅色。只改对比色，保留图层、标记和点击状态。
    private func updateIndicatorInk() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let ink = style.indicatorInk
            dotColor = ink.withAlphaComponent(DisplayPreferenceConstants.indicatorOpacity).cgColor
            let lineColor = ink.withAlphaComponent(0.35).cgColor
            pinLines.values.forEach { $0.backgroundColor = lineColor }
            for (index, dot) in dotLayers.enumerated() {
                if items[index].kind == .separator {
                    tileLayers[index]?.backgroundColor = lineColor
                } else if let dot {
                    applyIndicatorInk(to: dot, at: index)
                }
            }
        }
        CATransaction.commit()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        guard !items.isEmpty else { return }
        // 副本跨屏时也要按自身主题解析运行点和短线的语义色。
        effectiveAppearance.performAsCurrentDrawingAppearance { rebuildLayers() }
        relayout()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if let window, window !== newWindow {
            pendingOrder = nil
            organizer?.dismiss()
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidHide() {
        super.viewDidHide()
        organizer?.dismiss()
        suspendTip()
    }

    override func layout() {
        super.layout()
        relayout()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero,
                                       options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    // MARK: Geometry (main axis = direction of the dock)

    private var vertical: Bool { metrics.orientation != .bottom }
    private var mainLength: CGFloat { metrics.orientation.length(of: bounds) }
    private var shelf: NSRect { metrics.shelf(in: bounds, items: items, fillsEdge: pages.overflows) }

    private func mainCoord(_ p: NSPoint) -> CGFloat { vertical ? bounds.height - p.y : p.x }
    private func mainCenter(of r: NSRect) -> CGFloat { vertical ? bounds.height - r.midY : r.midX }

    /// `cross` is measured in the copy, from the shelf's outer edge (not the physical screen edge).
    private func makeRect(mainCenter: CGFloat, mainSize: CGFloat, cross: CGFloat, crossSize: CGFloat) -> NSRect {
        metrics.orientation.strip(in: bounds, start: mainCenter - mainSize / 2, length: mainSize,
                                  distance: cross, thickness: crossSize)
    }

    private func currentRects() -> [NSRect] {
        let m = metrics
        let depth = vertical ? bounds.width : bounds.height
        let cells = m.layout(pageTiles, length: mainLength, depth: depth, pointer: lastMain, hover: hoverAmount,
                             centerTiles: centerTiles || pages.overflows)
        let now = Date()
        return pageTiles.enumerated().map { i, item in
            let (c, size) = cells[i]
            switch item.kind {
            case .separator:
                return makeRect(mainCenter: c, mainSize: size, cross: m.iconEdge + m.base * 0.1, crossSize: m.base * 0.8)
            case .spacer:
                return makeRect(mainCenter: c, mainSize: size, cross: m.iconEdge, crossSize: 1)
            default:
                var cross = m.iconEdge
                if let t = bounceStart[item.id] {
                    let dt = now.timeIntervalSince(t)
                    cross += CGFloat(abs(sin(dt * .pi / 0.8))) * m.base * 0.45
                    cross = min(cross, depth - size)
                }
                return makeRect(mainCenter: c, mainSize: size, cross: cross, crossSize: size)
            }
        }
    }

    private func layoutDot(at index: Int) {
        guard let dot = dotLayers[index], rects.indices.contains(index) else { return }
        let hollow = dot.borderWidth > 0
        let diameter = hollow ? metrics.ringDiameter : metrics.dotDiameter
        let length = index == markedIndex ? metrics.markLength : diameter
        dot.cornerRadius = diameter / 2
        var frame = makeRect(mainCenter: mainCenter(of: rects[index]), mainSize: length,
                             cross: hollow ? metrics.ringEdge : metrics.dotEdge, crossSize: diameter)
        if hollow {
            let scale = dot.contentsScale
            frame.origin.x = (frame.minX * scale).rounded() / scale
            frame.origin.y = (frame.minY * scale).rounded() / scale
        }
        dot.frame = frame
    }

    private func separatorFrame(at center: CGFloat) -> NSRect {
        makeRect(mainCenter: center, mainSize: 1, cross: metrics.iconEdge + metrics.base * 0.1,
                 crossSize: metrics.base * 0.8)
    }

    /// Recomputes the geometry and moves the layers (no implicit animations).
    private func relayout() {
        guard !pageTiles.isEmpty, tileLayers.count == items.count else {
            rects = Array(repeating: .zero, count: items.count)
            tipBox.opacity = 0
            return
        }
        // 非本页没有图层也没有命中；拖放、预览和右键菜单始终传递完整模型的下标。
        if pageRange != items.indices {
            rects = Array(repeating: .zero, count: items.count)
            rects[pageRange] = currentRects()[...]
        } else {
            rects = currentRects()
        }
        let m = metrics

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for i in pageRange {
            let item = items[i], r = rects[i]
            switch item.kind {
            case .separator:
                tileLayers[i]?.frame = separatorFrame(at: mainCenter(of: r))
            case .spacer:
                break
            default:
                tileLayers[i]?.frame = r
                if let count = countLayers[i] { count.frame = NSRect(origin: .zero, size: r.size) }
                layoutDot(at: i)
            }
        }
        // 以实际放大后的两格边缘为准，图标弹跳不带动分隔线。
        for (i, line) in pinLines {
            let before = mainCenter(of: rects[i - 1]) + m.orientation.length(of: rects[i - 1]) / 2
            let after = mainCenter(of: rects[i]) - m.orientation.length(of: rects[i]) / 2
            line.frame = separatorFrame(at: (before + after) / 2)
        }
        let slot = hoverPoint.flatMap { hoverSlot(at: $0) }
        if trackingTip && hovering { targetTip(slot?.index) }
        updateTip()
        CATransaction.commit()
        if hovering { reportHover(slot) }
    }

    // MARK: Pointer names. Never hold back the slot reported to the preview controllers.

    private func refreshTipMode() {
        let mode = HoverNameMode.load(defaults: defaults)
        guard mode != tipMode else { return }
        tipMode = mode
        tipDwell.cancel()
        if trackingTip { targetTip(hoverPoint.flatMap { hoverSlot(at: $0)?.index }) }
        redrawTip()
    }

    private func suspendTip() {
        trackingTip = false
        tipDwell.cancel()
        if tipBox.opacity > 0 { redrawTip() }
    }

    private func targetTip(_ index: Int?) {
        let named = index.flatMap { items[$0].name.isEmpty ? nil : $0 }
        tipDwell.move(to: named, mode: tipMode, visible: tipBox.opacity > 0) { [weak self] in
            self?.redrawTip()
        }
    }

    func previewShown(_ panel: NSWindow) {
        previewPanel = panel
        if tipBox.opacity > 0 { redrawTip() }
    }

    /// 停留到期或面板出现时，放大动画可能早已结束。只更新已有的两个名称图层。
    private func redrawTip() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        updateTip()
        CATransaction.commit()
    }

    private func updateTip() {
        guard let k = tipDwell.ready, pageRange.contains(k),
              tipMode == .delayed || hoverAmount > 0.01 else {
            tipBox.opacity = 0
            return
        }
        let padding = HoverNameStyle.padding
        if tipIndex != k {
            tipIndex = k
            let font = NSFont.systemFont(ofSize: HoverNameStyle.fontSize)
            let size = NSAttributedString(string: items[k].name, attributes: [.font: font]).size()
            tipSize = CGSize(width: ceil(size.width) + 2 * padding.width, height: ceil(size.height) + 2 * padding.height)
            tipText.string = items[k].name
        }
        let area = tipArea.map(bounds.intersection) ?? bounds
        guard let frame = metrics.orientation.hoverNameFrame(for: rects[k], size: tipSize, in: area) else {
            tipBox.opacity = 0
            return
        }
        if let previewPanel, previewPanel.isVisible, let window,
           previewPanel.frame.intersects(window.convertToScreen(convert(frame, to: nil))) {
            tipBox.opacity = 0
            return
        }
        let limited = frame.width < tipSize.width
        let truncation: CATextLayerTruncationMode = limited ? .middle : .none
        if tipBox.bounds.size != frame.size || tipText.truncationMode != truncation {
            tipText.truncationMode = truncation
            tipText.frame = CGRect(origin: .zero, size: frame.size)
                .insetBy(dx: limited ? padding.width : 0, dy: padding.height)
        }
        tipBox.frame = frame
        tipBox.opacity = tipMode == .delayed ? 1 : Float(hoverAmount)
    }

    private func index(at p: NSPoint) -> Int? {
        guard !pages.overflows || (!copyRetired && bounds.contains(p)) else { return nil }
        return pageRange.first { i in
            items[i].isTile && hitBounds(for: rects[i]).contains(p)
        }
    }

    /// The copy owns half the gap on each side of a tile, not just its painted icon.
    private func hitBounds(for r: NSRect) -> NSRect {
        let half = metrics.spacing / 2
        switch metrics.orientation {
        case .bottom: return NSRect(x: r.minX - half, y: 0, width: r.width + 2 * half, height: r.maxY)
        case .left:   return NSRect(x: 0, y: r.minY - half, width: r.maxX, height: r.height + 2 * half)
        case .right:  return NSRect(x: r.minX, y: r.minY - half, width: bounds.width - r.minX, height: r.height + 2 * half)
        }
    }

    /// On the shelf the whole tile column can be hovered, even above its ink. Outside
    /// the shelf only an actual (possibly magnified) icon can intercept travel to the panel.
    private func hoverSlot(at point: NSPoint) -> (index: Int, area: NSRect)? {
        guard !pages.overflows || bounds.contains(point) else { return nil }
        let shelf = self.shelf
        let onShelf = shelf.contains(point)
        for i in pageRange where items[i].isTile {
            let r = rects[i]
            let area = onShelf
                ? makeRect(mainCenter: mainCenter(of: r), mainSize: (vertical ? r.height : r.width) + metrics.spacing,
                           cross: 0, crossSize: metrics.shelfThickness).intersection(shelf)
                : hitBounds(for: r)
            if area.contains(point) { return (i, area) }
        }
        return nil
    }

    // MARK: Animation

    /// One animation frame (time-based, so speed does not depend on the refresh rate).
    private func step(dt: CGFloat) -> Bool {
        let goal: CGFloat = hovering ? 1 : 0
        if style.reduceMotion {
            hoverAmount = goal
        } else {
            hoverAmount += (goal - hoverAmount) * (1 - exp(-dt * (hovering ? 24 : 14)))
        }
        if abs(goal - hoverAmount) < 0.002 { hoverAmount = goal }

        let now = Date()
        bounceStart = bounceStart.filter { now.timeIntervalSince($0.value) < 12 }

        relayout()

        let done = hoverAmount == goal && bounceStart.isEmpty
        if done && !hovering { tipDwell.cancel() }
        return !done
    }

    // MARK: Mouse

    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }

    override func mouseMoved(with event: NSEvent) {
        guard browser == nil, organizer == nil else { return }
        let p = convert(event.locationInWindow, from: nil)
        // The window reaches far above the shelf (magnified icons, bounce, labels): only that
        // zone counts, as with the real Dock.
        guard isInActiveZone(p) else {
            endHover()
            return
        }
        trackHover(at: p)
    }

    /// Only a previously hovered copy resumes. Recompute the magnified geometry before
    /// checking whether a point above the new shelf still lies on an actual icon.
    func resumeHover(atWindowPoint point: NSPoint) {
        guard organizer == nil else { return }
        let p = convert(point, from: nil)
        guard bounds.contains(p), !pageTiles.isEmpty else {
            reportHover(nil)
            driver.start()
            return
        }
        // 重排可以恢复图标放大和预览区域；停留计时必须等下一次真实指针输入。
        trackHover(at: p, resuming: true)
        if !isInActiveZone(p) { endHover() }
    }

    private func trackHover(at p: NSPoint, resuming: Bool = false) {
        lastMain = mainCoord(p)
        hoverPoint = p
        trackingTip = (!resuming || tipMode == .original) && trackingMenu == nil && dragSequence == nil && !copyRetired
        relayout()                       // magnification follows the cursor with no lag
        if hoverAmount < 1 { driver.start() }
    }

    /// Like the real Dock: the hover starts on the shelf, then lasts while the pointer stays on
    /// the shelf or on the (magnified) icons.
    private func isInActiveZone(_ p: NSPoint) -> Bool {
        bounds.contains(p) && (shelf.contains(p) || (hovering && index(at: p) != nil))
    }

    /// Whether the copy takes the pointer at this window point (shelf, or magnified icons while
    /// hovering). Elsewhere its window lets clicks through to the windows below.
    func wantsMouse(atWindowPoint p: NSPoint) -> Bool {
        if pages.overflows && pageControls.bounds.contains(pageControls.convert(p, from: nil)) { return true }
        return isInActiveZone(convert(p, from: nil))
    }

    func syncCoveredHover(atWindowPoint point: NSPoint) {
        let p = convert(point, from: nil)
        guard p != hoverPoint, browser == nil, !holdsShelfOpen, isInActiveZone(p) else { return }
        trackHover(at: p)
    }

    /// Ends the hover when the window stops taking the pointer (no mouseExited comes then).
    func endHover() {
        guard hovering else { return }
        finishHover()
    }

    private func finishHover() {
        hoverPoint = nil
        if tipMode != .original { suspendTip() }
        reportHover(nil)
        driver.start()
    }

    /// Send the same slot used by the label. An unchanged tile needs a fresh area only
    /// when the pointer leaves the one already reported (e.g. onto a magnified overhang).
    private func reportHover(_ slot: (index: Int, area: NSRect)?) {
        if let slot, let point = hoverPoint {
            guard reportedIndex != slot.index || !reportedArea.contains(point) else { return }
            reportedIndex = slot.index
            reportedArea = slot.area
            onHoverItem?(actionItem(at: slot.index), rects[slot.index], slot.area)
        } else if reportedIndex != nil {
            reportedIndex = nil
            onHoverItem?(nil, .zero, .zero)
        }
    }

    override func mouseExited(with event: NSEvent) {
        finishHover()
    }

    private func actionItem(at index: Int) -> DockItem? {
        let item = items[index]
        return pages.overflows ? item.exactCopyItem : item
    }

    private func item(at event: NSEvent) -> DockItem? {
        index(at: convert(event.locationInWindow, from: nil)).flatMap { actionItem(at: $0) }
    }

    override func mouseDown(with event: NSEvent) {
        if let organizer {
            let point = convert(event.locationInWindow, from: nil)
            return organizer.begin(event, at: point, index: index(at: point))
        }
        onPress?()
        mouseShortcuts.begin(event, at: item(at: event))
    }

    override func mouseDragged(with event: NSEvent) {
        guard let organizer else { return super.mouseDragged(with: event) }
        organizer.move(event, to: convert(event.locationInWindow, from: nil))
    }

    override func mouseUp(with event: NSEvent) {
        if let organizer { return organizer.end(event, at: convert(event.locationInWindow, from: nil)) }
        let index = index(at: convert(event.locationInWindow, from: nil))
        let hit = index.flatMap { actionItem(at: $0) }
        mouseShortcuts.end(event, at: hit.flatMap { canUseFolder($0) ? $0 : nil },
                           on: window?.screen, showPanel: activate) { [weak self, generation] fallback in
            guard let self, self.generation == generation, let index, let hit, self.pageRange.contains(index),
                  self.actionItem(at: index) == hit, let copy = self.window as? DockWindow else { return false }
            return copy.chooseWindow(for: hit, icon: self.rects[index]) { [weak self] in
                if self?.generation == generation { fallback() }
            }
        }
    }

    override func otherMouseDown(with event: NSEvent) {
        guard organizer == nil else { return }
        guard event.buttonNumber == MouseShortcutConstants.middleButton,
              MouseGesture.middleClick.action(in: mouseShortcuts.defaults) != .off,
              let item = item(at: event), item.kind == .app else { return super.otherMouseDown(with: event) }
        onPress?()
        mouseShortcuts.begin(event, at: item)
    }

    override func otherMouseUp(with event: NSEvent) {
        guard organizer == nil else { return }
        guard event.buttonNumber == MouseShortcutConstants.middleButton else { return super.otherMouseUp(with: event) }
        mouseShortcuts.end(event, at: item(at: event), on: window?.screen, showPanel: activate)
    }

    override func scrollWheel(with event: NSEvent) {
        guard organizer == nil else { return }
        let action = mouseShortcuts.scrollAction(event)
        guard action != .off, let item = item(at: event), item.kind == .app else {
            return super.scrollWheel(with: event)
        }
        mouseShortcuts.interrupt()
        onPress?()
        mouseShortcuts.actions.perform(action, for: item, on: window?.screen)
    }

    private func activate(_ item: DockItem) {
        if item.kind == .launchGroups {
            showDockGroup(choosing: false)
        } else if item.kind == .windowPins {
            if let screen = window?.screen { panels.windowPins?.show(on: screen, fromCopy: true) }
        } else if item.kind == .fileTray { fileTray.show(on: window?.screen) }
        else { DockActions.activate(item, on: window?.screen) }
    }

    private func showDockGroup(choosing: Bool) {
        guard defaults.launchGroupDockAvailable, let dock = window as? DockWindow,
              let screen = ScreenGeometry.screen(withID: dock.displayID),
              let index = items.firstIndex(where: { $0.kind == .launchGroups }) else { return }
        guard choosing || panels.selectDockGroup() else {
            // Never present an unrelated group's confirmation button as the configured shortcut.
            panels.launchPanel.close()
            let rect = pages.usesMore ? pageControls.convert(pageControls.bounds, to: self) : rects[index]
            launchGroupMenu(reminder: true).popUp(positioning: nil, at: NSPoint(x: rect.midX, y: rect.midY), in: self)
            return
        }
        panels.launchPanel.show(on: screen)
    }

    private func launchGroupMenu(reminder: Bool = false) -> NSMenu {
        resetTileMenu()
        let menu = NSMenu()
        menu.delegate = self
        if reminder {
            menu.addItem(withTitle: LaunchGroupDock.reminder, action: nil, keyEquivalent: "").isEnabled = false
            menu.addItem(.separator())
        }
        menu.addItem(withTitle: LaunchGroupDock.change, action: #selector(chooseDockGroup(_:)), keyEquivalent: "").target = self
        menu.retireOnPresentation(defaults)
        tileMenu = menu
        return menu
    }

    @objc private func chooseDockGroup(_ sender: NSMenuItem) {
        guard let tileMenu, sender.menu === tileMenu else { return }
        showDockGroup(choosing: true)
    }

    // MARK: Drag and drop

    var openDroppedFiles: ([URL], ApplicationTarget) -> Void = { urls, app in
        let request = PresentationRequest()
        app.open(urls, completion: request.report)
    }

    private func highlightDrop(_ index: Int?) {
        if index == nil { dropIdentity = nil }
        if index.map({ items[$0].kind }) != .folder { dropFolder = nil }
        guard index != dropIndex else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let current = dropIndex, let icon = tileLayers[current] {
            icon.borderWidth = 0
            icon.cornerRadius = 0
        }
        dropIndex = index
        if index == nil { dropApplication = nil }
        if let index, let icon = tileLayers[index] {
            icon.borderColor = NSColor.controlAccentColor.cgColor
            icon.borderWidth = FileTrayConstants.dropBorderWidth
            icon.cornerRadius = icon.bounds.width * FileTrayConstants.dropRadiusFraction
        }
        CATransaction.commit()
    }

    /// Check the payload once per negotiated target, never on every pointer tick. On release
    /// require the same files, directory and configuration, not just the same pasteboard name.
    private func folderOperation(_ sender: NSDraggingInfo, item: DockItem, urls: [URL]?) -> NSDragOperation {
        guard let target = item.shelf, shelfCopy == nil, sender.draggingSourceOperationMask.contains(.copy),
              let dock = window as? DockWindow, sender.draggingDestinationWindow === dock,
              let key = dock.settingsDisplayKey?(), dock.allowsShelf != nil, allowsFolder(item) else { return [] }
        if let urls {
            guard let dropFolder, dropFolder == ShelfCopyDrop(urls: urls, target: target, displayKey: key,
                                                            defaults: defaults) else { return [] }
        } else if dropFolder?.target != target {
            guard ShelfFolders.load(defaults)?.copyOnDrop == true,
                  let files = FileDrop.urls(from: sender.draggingPasteboard) else { return [] }
            dropFolder = ShelfCopyDrop(urls: files, target: target, displayKey: key, defaults: defaults)
        }
        return dropFolder?.permitted(in: defaults) == true ? .copy : []
    }

    private func reviewDrop(on item: DockItem) -> Bool {
        guard let dropFolder, let dock = window as? DockWindow, let key = dock.settingsDisplayKey?(),
              let screen = ScreenGeometry.screen(withID: dock.displayID) else { return false }
        let panel = ShelfCopyPanel(drop: dropFolder, defaults: defaults) { [weak self, weak dock] in
            guard let self, let dock, self.window === dock, dock.settingsDisplayKey?() == key,
                  dock.allowsShelf != nil, self.items.contains(item) else { return false }
            return self.allowsFolder(item)
        }
        panel.dismissed = { [weak self] in self?.shelfCopy = nil }
        shelfCopy = panel
        presentShelfCopy(panel, screen)
        return shelfCopy === panel
    }

    private func dropOperation(_ sender: NSDraggingInfo, on item: DockItem, urls: [URL]? = nil) -> NSDragOperation {
        let mask = sender.draggingSourceOperationMask
        let board = sender.draggingPasteboard
        switch item.kind {
        case .folder:
            return folderOperation(sender, item: item, urls: urls)
        case .fileTray:
            guard !defaults.presentationProtected, fileTray.tray.defaults.fileTrayAvailable else { return [] }
            return FileDrop.operation(for: mask, pasteboard: board)
        case .trash:
            guard mask.contains(.move),
                  board.canReadObject(forClasses: [NSURL.self], options: FileTrayConstants.fileOptions)
            else { return [] }
            return .move
        case .app:
            guard defaults.openFilesOnDrop,
                  !FileDrop.requiresRunConfirmation(appID: item.id, urls: urls ?? FileDrop.urls(from: board))
            else { return [] }
            return FileDrop.operation(for: mask, pasteboard: board)
        default: return []
        }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        suspendTip()
        panels.browser?.dismiss()
        return draggingUpdated(sender)
    }

    override func wantsPeriodicDraggingUpdates() -> Bool { true }

    /// The preview owns the shelf slot. A release still needs a separately negotiated drop on the icon.
    private func dragHover(_ sender: NSDraggingInfo, at point: NSPoint) {
        guard let controller = panels.dragWindows, let dock = window as? DockWindow,
              defaults.dragWindowsEnabled else { return }
        guard let slot = hoverSlot(at: point) else { return controller.exited(sender, from: dock) }
        let item = items[slot.index]
        guard item.kind == .app, item.isRunning else { return controller.removed(dock) }
        let anchor = dock.convertToScreen(convert(slot.area, to: nil))
        controller.update(sender, from: dock, index: slot.index, anchor: anchor, orientation: metrics.orientation)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        panels.organizer?.dismiss()
        guard !copyRetired, retiredDrag != sender.draggingSequenceNumber else { return [] }
        dragSequence = sender.draggingSequenceNumber
        let point = convert(sender.draggingLocation, from: nil)
        dragHover(sender, at: point)
        let id = FileDragID(sender)
        if dropIdentity != id { highlightDrop(nil) }
        let i = index(at: point)
        let operation = i.map { dropOperation(sender, on: items[$0]) } ?? []
        if !operation.isEmpty, let i, items[i].kind == .app {
            if i != dropIndex { dropApplication = ApplicationTarget(items[i]) }
            guard dropApplication != nil else { highlightDrop(nil); return [] }
        }
        highlightDrop(operation.isEmpty ? nil : i)
        if !operation.isEmpty { dropIdentity = id }
        return operation
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        dragSequence = nil
        highlightDrop(nil)
        if let dock = window as? DockWindow { panels.dragWindows?.exited(sender, from: dock) }
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        panels.dragWindows?.ended(sender)
        if sender.draggingSequenceNumber == retiredDrag { retiredDrag = nil }
        if sender.draggingSequenceNumber == dragSequence { dragSequence = nil }
        if sender.draggingSequenceNumber == dropIdentity?.sequence { highlightDrop(nil) }
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        panels.dragWindows?.ended(sender)
        defer { dragSequence = nil; highlightDrop(nil) }
        // An app may quit during a drag and shift the Trash under the pointer.
        guard dropIdentity == FileDragID(sender),
              sender.draggingDestinationWindow === window ||
                (!defaults.dragWindowsEnabled && sender.draggingDestinationWindow == nil),
              let i = dropIndex, i == index(at: convert(sender.draggingLocation, from: nil)),
              let urls = FileDrop.urls(from: sender.draggingPasteboard),
              !dropOperation(sender, on: items[i], urls: urls).isEmpty else { return false }
        switch items[i].kind {
        case .folder:
            return reviewDrop(on: items[i])
        case .fileTray:
            return fileTray.tray.store.add(urls)
        case .trash:
            let request = PresentationRequest(defaults: defaults)
            NSWorkspace.shared.recycle(urls) { _, error in request.report(error) }
        case .app:
            // Bundle(url:) may cache a previous installation even after an update.
            guard let selected = dropApplication, selected == ApplicationTarget(items[i]) else { return false }
            openDroppedFiles(urls, selected)
        default: return false
        }
        return true
    }

    // Track this shelf's own menu only; opening a menu on another display must not pin this one.
    func menuWillOpen(_ menu: NSMenu) {
        trackingMenu = menu
        suspendTip()
    }

    func retireTileMenu() {
        // 控制器移除此副本后，即使旧视图还被持有，也不再签发交换请求。
        copyRetired = true
        shelfCopy?.close()
        pageControls.retire()
        retireInteraction()
    }

    private func resetTileMenu() {
        pendingSwap?.retire()
        pendingOrder = nil
        pendingSettings = nil
        moreIsCurrent = nil
        tileMenu?.discardPrivateItems()
        tileMenu = nil
    }

    /// Keep a retained hover tied to the original strip and page, even after switching back.
    func folderCheck(for item: DockItem) -> (() -> Bool)? {
        guard item.kind == .folder else { return nil }
        return { [weak self, generation] in
            guard let self, self.generation == generation else { return false }
            return self.allowsFolder(item)
        }
    }

    private func allowsFolder(_ item: DockItem) -> Bool {
        guard !copyRetired, !defaults.presentationProtected else { return false }
        guard let shelf = item.shelf else { return true }
        guard item.url == shelf.url, shelf.selected(in: defaults) else { return false }
        return (window as? DockWindow)?.allowsShelf?(shelf) ?? (shelf.scope == .all)
    }

    private func canUseFolder(_ item: DockItem) -> Bool {
        guard item.kind == .folder else { return true }
        return allowsFolder(item) && item.shelf?.isCurrent != false
    }

    // 极短边只保留一个可通过“浏览本屏副本”打开的原生菜单，不回读系统条目或历史。
    func showMore(isCurrent: @escaping () -> Bool = { true }) {
        guard canNavigate, pages.usesMore else { return }
        onPress?()
        mouseShortcuts.interrupt()
        resetHover()
        guard isCurrent(), let menu = moreMenu() else { return }
        moreIsCurrent = isCurrent
        defer { if tileMenu === menu { resetTileMenu() } }
        let center = NSPoint(x: pageControls.bounds.midX, y: pageControls.bounds.midY)
        menu.popUp(positioning: nil, at: center, in: pageControls)
    }

    private func moreItem(at index: Int) -> DockItem? {
        var item = items[index]
        item.startsPinSection = false // 菜单没有分隔装饰，行身份也不应随它变化。
        guard item.isTile, !defaults.presentationProtected || item.kind == .app || item.kind == .trash else { return nil }
        switch item.kind {
        case .folder: guard canUseFolder(item) else { return nil }
        case .fileTray: guard defaults.fileTrayAvailable else { return nil }
        case .windowPins: guard defaults.windowPinsEnabled, defaults.windowPinsOnCopies else { return nil }
        case .launchGroups: guard defaults.launchGroupDockAvailable else { return nil }
        default: break
        }
        return item.exactCopyItem
    }

    func moreMenu() -> NSMenu? {
        guard canNavigate, pages.usesMore else { return nil }
        resetTileMenu()
        let menu = NSMenu(title: DockPaging.more)
        menu.delegate = self
        menu.autoenablesItems = false
        for i in items.indices {
            guard let item = moreItem(at: i) else { continue }
            let title = defaults.presentationProtected && item.kind == .app ? "应用 \(menu.numberOfItems + 1)" : item.name
            let row = menu.addItem(withTitle: title, action: #selector(openMore(_:)), keyEquivalent: "")
            row.tag = i
            row.target = self
            row.representedObject = item
            let image = IconCache.image(for: item).copy() as? NSImage
            image?.size = DisplayPreferenceConstants.runningMenuIcon
            row.image = image
        }
        guard menu.numberOfItems > 0 else { return nil }
        menu.retireOnPresentation(defaults)
        tileMenu = menu
        return menu
    }

    @objc private func openMore(_ row: NSMenuItem) {
        guard !copyRetired, pages.usesMore, moreIsCurrent?() != false, let tileMenu, row.menu === tileMenu,
              items.indices.contains(row.tag), let item = row.representedObject as? DockItem,
              moreItem(at: row.tag) == item else { return }
        resetTileMenu()
        if item.opensPanel { activate(item) }
        else { mouseShortcuts.actions.activate(item, window?.screen) }
    }

    func menuDidClose(_ menu: NSMenu) {
        if trackingMenu === menu { trackingMenu = nil }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        if let organizer, organizer.drag != nil { organizer.dismiss(); return nil }
        pendingPin?.retire()
        resetTileMenu()
        mouseShortcuts.interrupt()
        onPress?()
        guard let i = index(at: convert(event.locationInWindow, from: nil)) else { return nil }
        guard let item = actionItem(at: i), item.installationCurrent else { return nil }
        if item.kind == .folder && !allowsFolder(item) { return nil }
        if defaults.presentationProtected, item.kind != .app && item.kind != .trash { return nil }
        if item.kind == .launchGroups { return defaults.launchGroupDockAvailable ? launchGroupMenu() : nil }
        let menu = NSMenu()
        menu.delegate = self
        // 运行项退出后可能只剩已隐藏的最近记录。普通固定项仍沿用原有菜单生命周期。
        if pages.overflows || item.runningOnly || item.inRecentSection { tileMenu = menu }
        defer { menu.retireOnPresentation(defaults) }
        @discardableResult
        func add(_ t: String, _ sel: Selector) -> NSMenuItem {
            let m = NSMenuItem(title: t, action: sel, keyEquivalent: "")
            m.target = self
            m.representedObject = item
            menu.addItem(m)
            return m
        }
        if item.kind == .fileTray || item.kind == .windowPins {
            add(item.kind == .fileTray ? FileTrayConstants.menuTitle : WindowPinDefaults.menuTitle, #selector(menuOpen(_:)))
            return menu
        }
        if item.kind == .trash {
            menu.autoenablesItems = false
            add(TrashMenuConstants.open, #selector(menuOpen(_:)))
            menu.addItem(.separator())
            let empty = add(TrashMenuConstants.empty, #selector(menuEmptyTrash(_:)))
            if let full = trashIsFull() { empty.isEnabled = full }
            return menu
        }

        let title = NSMenuItem(title: item.name, action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        menu.addItem(.separator())
        if item.kind == .folder {
            tileMenu = menu
            guard item.shelf?.isCurrent != false else {
                menu.addItem(withTitle: ShelfFolderDefaults.unavailable, action: nil, keyEquivalent: "").isEnabled = false
                return menu
            }
        }
        addRecentProjects(to: menu, for: item, defaults: defaults, history: projectHistory, receiver: projectReceiver)
        appShortcuts.add(to: menu, for: item)
        if let dock = window as? DockWindow {
            panels.menuSearch?.add(to: menu, for: item, on: dock.displayID)
        }
        add(item.isRunning ? "Show" : "Open", #selector(menuOpen(_:)))
        if item.kind == .app || item.kind == .folder {
            add("Show in Finder", #selector(menuReveal(_:)))
        }
        if item.kind == .app, let action = CopyPinMenu(in: menu, at: i, icons: self) {
            pendingPin = action
        }
        if items[i].pin != nil, let order = pinOrder(), order.visible.contains(i) {
            let row = add(PinOrderStyle.title, #selector(organizePins(_:)))
            row.representedObject = order
            row.toolTip = PinOrderStyle.help
            pendingOrder = row
        }
        if !copyRetired, items[i].pin != nil, let action = CopyPinSwapMenu(in: menu, at: i, icons: self) {
            pendingSwap = action
        }
        if item.kind == .app, item.id == TrashMenuConstants.finderID {
            panels.pinSetMenu.add(to: menu)
            if defaults.launchGroupsAvailable { add(LaunchGroupDefaults.menuTitle, #selector(menuGroups)) }
            if toolPanel.isEnabled { add(ToolLayout.menuTitle, #selector(menuTools)) }
        }
        if item.kind == .app && item.isRunning && item.id != "com.apple.finder" {
            add("Hide", #selector(menuHide(_:)))
            add("Quit", #selector(menuQuit(_:)))
        }
        if item.kind == .app, !copyRetired, !defaults.presentationProtected,
           panels.showCopySettings != nil, let dock = window as? DockWindow {
            menu.addItem(.separator())
            let row = add(DisplayPreferenceConstants.copySettingsTitle, #selector(menuCopySettings(_:)))
            row.representedObject = dock.settingsDisplayKey?()
            if row.representedObject == nil {
                row.action = nil
                row.isEnabled = false
                row.toolTip = DisplayPreferenceConstants.copySettingsUnavailable
            } else {
                pendingSettings = row
            }
        }
        return menu
    }

    func pinOrder() -> PinSetStore.CopyPinOrder? {
        guard !copyRetired, dragSequence == nil, panels.dragWindows?.active != true, panels.browser == nil,
              let dock = window as? DockWindow, let key = dock.settingsDisplayKey?(),
              let order = panels.pinSets.pinOrder(on: key, page: items[pageRange]),
              dock.displayedPinSet == order.group.id else { return nil }
        return order
    }

    func pinTrack(for order: PinSetStore.CopyPinOrder) -> PinDropTrack? {
        guard pageRange == order.page, order.visible.allSatisfy({ visibleAppFrame(at: $0) != nil }) else { return nil }
        return PinDropTrack(tiles: rects[order.visible], edge: metrics.orientation,
                            shelf: shelf.intersection(visibleRect), spacing: metrics.spacing)
    }

    @objc private func organizePins(_ sender: NSMenuItem) {
        guard sender === pendingOrder, sender.menu != nil, panels.organizer == nil,
              let order = sender.representedObject as? PinSetStore.CopyPinOrder,
              (window as? DockWindow)?.copyStatus == .shown, pinOrder() == order else { return }
        pendingOrder = nil
        pendingSwap?.retire()
        prepareToBrowse()
        guard let panel = PinOrganizer(icons: self, order: order) else { return }
        panels.organizer = panel
        panel.show()
    }

    @objc private func menuCopySettings(_ sender: NSMenuItem) {
        guard sender === pendingSettings, sender.menu != nil else { NSSound.beep(); return }
        pendingSettings = nil
        guard let key = sender.representedObject as? String,
              let dock = window as? DockWindow, dock.settingsDisplayKey?() == key,
              let show = panels.showCopySettings else { NSSound.beep(); return }
        show(key)
    }

    @objc private func menuTools() { toolPanel.show(on: window?.screen) }

    @objc private func menuGroups() {
        guard defaults.launchGroupsAvailable else { return }
        panels.launchPanel.show(on: window?.screen)
    }

    @objc private func menuOpen(_ s: NSMenuItem) {
        guard let item = s.representedObject as? DockItem else { return }
        if item.kind == .folder {
            guard let tileMenu, s.menu === tileMenu, canUseFolder(item) else { return }
            return mouseShortcuts.actions.activate(item, window?.screen)
        }
        activate(item)
    }
    @objc private func menuEmptyTrash(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? DockItem, item.kind == .trash else { return }
        FinderTrash.requestEmpty(item)
    }

    @objc private func menuReveal(_ s: NSMenuItem) {
        guard let item = s.representedObject as? DockItem else { return }
        if item.kind == .folder {
            guard let tileMenu, s.menu === tileMenu, canUseFolder(item) else { return }
            return mouseShortcuts.actions.reveal(item.url)
        }
        guard item.installationCurrent else { return }
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }
    @objc private func menuHide(_ s: NSMenuItem) {
        guard let item = s.representedObject as? DockItem else { return }
        DockActions.runningApp(for: item)?.hide()
    }
    @objc private func menuQuit(_ s: NSMenuItem) {
        guard let item = s.representedObject as? DockItem else { return }
        DockActions.runningApp(for: item)?.terminate()
    }
}

/// 副本和设置示例共用底板。示例只混合设置窗口内的背景，不透到桌面。
final class DockShelfView: NSVisualEffectView {
    private let tint = NSView()
    private let shadowLayer = CALayer()
    private let outside = CAShapeLayer()
    private var style = DockStyle()
    private var radius: CGFloat = 0
    var accentColor = { NSColor.controlAccentColor }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        material = .hudWindow
        blendingMode = .behindWindow
        state = .active
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.cornerCurve = .continuous
        tint.wantsLayer = true
        tint.autoresizingMask = [.width, .height]
        addSubview(tint)
        NotificationCenter.default.addObserver(self, selector: #selector(updateColors),
                                               name: NSColor.systemColorsDidChangeNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func configure(style: DockStyle, metrics: DockMetrics) {
        self.style = style
        material = style.appearance.theme == .system ? .hudWindow : .popover
        state = style.usesSolidShelf ? .inactive : .active
        alphaValue = style.shelfOpacity
        radius = style.appearance.cornerRadius ?? metrics.cornerRadius
        updateColors()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard let layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.cornerRadius = min(radius, min(bounds.width, bounds.height) / 2)
        updateShadow(for: layer)
        CATransaction.commit()
    }

    /// 底板自身要裁剪材质。投影放在它正下方，挖掉底板内部，避免压暗半透明材质。
    private func updateShadow(for shelf: CALayer) {
        // 首次显示前，AppKit 可能还没把底板图层挂到父视图。
        guard style.shelfShadowOpacity > 0, !shelf.bounds.isEmpty, let host = superview?.layer else {
            shadowLayer.removeFromSuperlayer()
            return
        }
        if shadowLayer.superlayer !== host { host.insertSublayer(shadowLayer, at: 0) }
        shadowLayer.anchorPoint = shelf.anchorPoint
        shadowLayer.bounds = shelf.bounds
        shadowLayer.position = shelf.position
        shadowLayer.contentsScale = window?.backingScaleFactor ?? shelf.contentsScale
        shadowLayer.shadowRadius = DockShelfShadow.blur
        shadowLayer.shadowOpacity = style.shelfShadowOpacity
        shadowLayer.shadowOffset = .zero
        let shape = RoundedRectangle(cornerRadius: shelf.cornerRadius, style: .continuous)
        let outline = shape.path(in: shadowLayer.bounds).cgPath
        shadowLayer.shadowPath = outline

        let margin = DockShelfShadow.blur * 3
        let clip = CGMutablePath()
        clip.addRect(shadowLayer.bounds.insetBy(dx: -margin, dy: -margin))
        clip.addPath(outline)
        outside.contentsScale = shadowLayer.contentsScale
        outside.frame = shadowLayer.bounds
        outside.fillRule = .evenOdd
        outside.path = clip
        shadowLayer.mask = outside
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateColors()
        needsLayout = true
    }

    @objc private func updateColors() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // 指定主题时，副本会继承 Vibrant 外观，而预览是普通外观。用同一主题解析语义色。
        let colors = style.appearance.theme.override ?? effectiveAppearance
        colors.performAsCurrentDrawingAppearance {
            tint.layer?.backgroundColor = shelfColor().cgColor
            updateBorder()
        }
        CATransaction.commit()
    }

    private func updateBorder() {
        guard let layer else { return }
        switch style.effectiveShelfBorder {
        case .original:
            layer.borderWidth = DockShelfBorder.originalWidth
            layer.borderColor = NSColor.white.withAlphaComponent(DockShelfBorder.originalOpacity).cgColor
        case .none:
            layer.borderWidth = 0
            layer.borderColor = nil
        case .thin:
            layer.borderWidth = 1 / (window?.backingScaleFactor ?? layer.contentsScale)
            layer.borderColor = NSColor.labelColor.withAlphaComponent(DockShelfBorder.thinOpacity).cgColor
        case .prominent:
            layer.borderWidth = 1
            layer.borderColor = NSColor.labelColor.withAlphaComponent(DockShelfBorder.prominentOpacity).cgColor
        }
    }

    private func shelfColor() -> NSColor {
        let base = NSColor.windowBackgroundColor
        let opacity = style.usesSolidShelf ? 1 : (style.appearance.theme == .system ? 0 : DisplayPreferenceConstants.tintOpacity)
        let tint = style.shelfTint
        guard tint.mode != .none, tint.strength > 0 else { return base.withAlphaComponent(opacity) }
        let color = tint.mode == .accent ? accentColor() : tint.custom.color
        let fraction = CGFloat(tint.strength) / 100
        // HUD 本身就是背景，不能用浅色窗口底色盖住它。其余材质先混色，再沿用原有透明度。
        if opacity == 0 { return color.withAlphaComponent(fraction) }
        return (base.blended(withFraction: fraction, of: color) ?? base).withAlphaComponent(opacity)
    }
}

/// Window content: translucent or solid shelf with the icons on top.
final class DockRootView: NSView {
    private let shelf = DockShelfView()
    var shelfFrame: NSRect { shelf.frame.intersection(bounds) }
    let icons = IconsView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        addSubview(shelf)
        addSubview(icons)
        addSubview(icons.pageControls)
        icons.pageControls.isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func configure(items: [DockItem], settings: DockSettings, centerTiles: Bool, style: DockStyle = DockStyle(),
                   available: CGFloat = .greatestFiniteMagnitude) {
        appearance = style.appearance.theme.override
        effectiveAppearance.performAsCurrentDrawingAppearance {
            icons.configure(items: items, settings: settings, centerTiles: centerTiles, style: style, available: available)
        }
        shelf.configure(style: style, metrics: icons.metrics)
        needsLayout = true
    }

    func updateShelfStyle(_ style: DockStyle) {
        appearance = style.appearance.theme.override
        shelf.configure(style: style, metrics: icons.metrics)
        icons.updateShelfStyle(style)
    }

    override func layout() {
        super.layout()
        let m = icons.metrics
        let length = m.orientation.length(of: bounds)
        let t = m.shelfThickness
        var viewport = bounds
        if icons.pages.overflows {
            let end: CGRectEdge = m.orientation == .bottom ? .maxXEdge : .minYEdge
            let edge: CGRectEdge = m.orientation == .bottom ? .minYEdge : (m.orientation == .left ? .minXEdge : .maxXEdge)
            let nav = bounds.divided(atDistance: icons.pages.usesMore ? length : DockPaging.length, from: end)
            icons.pageControls.frame = nav.slice.divided(atDistance: t, from: edge).slice
            if !icons.pages.usesMore { viewport = nav.remainder }
        }
        icons.frame = viewport
        let frame = m.shelf(in: bounds, items: icons.items)
        if shelf.frame != frame {
            shelf.frame = frame
            // 调整放大倍数可能只移动原点，投影也要跟随。
            shelf.needsLayout = true
        }
    }
}
