import AppKit
import UniformTypeIdentifiers

struct DockItem: Equatable {
    enum Kind { case app, folder, launchGroups, windowPins, fileTray, trash, separator, spacer }
    let id: String
    let url: URL
    let name: String
    let isRunning: Bool
    let kind: Kind
    // True only for an extra app supplied by the running list, never a system tile.
    var runningOnly = false
    // 标记最近应用和该区自己的分隔线，与运行状态、其他分隔线的位置无关。
    var inRecentSection = false
    var pin: LaunchTarget?
    // 固定工具集的装饰只属于右侧（竖排时下方）的应用，不增设系统分区或可操作项目。
    var startsPinSection = false
    var shelf: ShelfFolder?

    var installationCurrent: Bool { pin?.isInstalledApp ?? true }
    var markKey: String { pin == nil ? id : url.path }

    func matchesPin(_ url: URL?, identifier: String?) -> Bool {
        guard let pin else { return true }
        return identifier == id && url?.standardizedFileURL.path == pin.url.path && pin.isInstalledApp
    }

    /// 同标识可能有多个安装。只忽略明确属于另一安装的进程，不以窗口数量推测隐藏。
    func isHidden(in applications: [NSRunningApplication]) -> Bool {
        guard kind == .app, isRunning else { return false }
        var executable: URL?
        for app in applications {
            guard let bundle = app.bundleURL, bundle.isFileURL, bundle.host?.isEmpty != false else { return false }
            guard bundle.standardizedFileURL.path == url.standardizedFileURL.path else { continue }
            guard MouseWindow.matches(app, self), app.processIdentifier > 0, !app.isActive, app.isHidden,
                  let binary = app.executableURL?.standardizedFileURL,
                  executable == nil || executable == binary else { return false }
            executable = binary
        }
        // 仅在要画空心时核实当前安装（含固定项保存的可执行文件身份）。
        guard let executable, exactCopyItem != nil else { return false }
        return executable == Bundle(url: url)?.executableURL?.standardizedFileURL
    }

    var opensPanel: Bool { kind == .launchGroups || kind == .windowPins || kind == .fileTray }
    var isTile: Bool { kind == .app || kind == .folder || opensPanel || kind == .trash }
}

extension Notification.Name {
    static let dockBounce = Notification.Name("DockEchoBounce")
}

/// Whether the Trash currently contains something (to pick the right icon).
enum TrashState {
    private(set) static var isFull = false

    // Legacy fallback when Finder's menu cannot be read but the directory is accessible.
    private static func homeTrashIsFull() -> Bool? {
        let path = NSHomeDirectory() + "/.Trash"
        return try? FileManager.default.contentsOfDirectory(atPath: path).contains { $0 != ".DS_Store" }
    }

    /// Finder sees the system Trash, including mounted volumes. A failed read is not an empty Trash.
    @discardableResult
    static func refresh(finderState: Bool? = FinderTrash.isFull(),
                        readHome: () -> Bool? = homeTrashIsFull) -> Bool {
        guard let full = finderState ?? readHome(), full != isFull else { return false }
        isFull = full
        return true
    }
}

enum DockModel {
    private static let finderURL = TrashMenuConstants.finderURL

    private static func entries(_ key: String) -> [[String: Any]] {
        DockSettings.value(key) as? [[String: Any]] ?? []
    }

    /// 先解析，再由各入口核实安装。预览需要保留缺失项来说明跳过原因。
    struct Tile: Equatable {
        let type: String?
        let url: URL?
        let label: String?
        let identifier: String?

        init(_ entry: [String: Any]) {
            let data = entry["tile-data"] as? [String: Any]
            let file = data?["file-data"] as? [String: Any]
            type = entry["tile-type"].map { $0 as? String ?? "" }
            url = (file?["_CFURLString"] as? String).flatMap { URL(string: $0) }
            label = data?["file-label"] as? String
            identifier = data?["bundle-identifier"].map { $0 as? String ?? "" }
        }
    }

    private static func tile(_ entry: [String: Any]) -> (url: URL, label: String?)? {
        let source = Tile(entry)
        guard let url = source.url, FileManager.default.fileExists(atPath: url.path) else { return nil }
        return (url, source.label)
    }

    static func appID(for url: URL) -> String {
        Bundle(url: url)?.bundleIdentifier ?? url.path
    }

    static func regularApplications() -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
    }

    static func fileTrayItem(defaults: UserDefaults = .standard) -> DockItem? {
        guard defaults.fileTrayEnabled else { return nil }
        return DockItem(id: FileTrayConstants.itemID, url: Bundle.main.bundleURL,
                        name: FileTrayConstants.title, isRunning: false, kind: .fileTray)
    }

    /// The tray is not part of the system Dock; changing its visibility needs
    /// neither an application rescan nor another read of the user's pinned files.
    @discardableResult
    static func syncFileTray(in items: inout [DockItem], defaults: UserDefaults) -> Bool {
        if let index = items.firstIndex(where: { $0.kind == .fileTray }) {
            guard !defaults.fileTrayEnabled else { return false }
            items.remove(at: index)
        } else {
            guard let index = items.firstIndex(where: { $0.kind == .trash }),
                  let tray = fileTrayItem(defaults: defaults) else { return false }
            items.insert(tray, at: index)
        }
        return true
    }

    /// One neutral launcher, independent of the running-app filter. Never put aliases on the shelf.
    @discardableResult
    static func syncWindowPins(in items: inout [DockItem], defaults: UserDefaults) -> Bool {
        let visible = defaults.windowPinsEnabled && defaults.windowPinsOnCopies
        if let index = items.firstIndex(where: { $0.kind == .windowPins }) {
            guard !visible else { return false }
            items.remove(at: index)
        } else {
            guard visible, let index = items.firstIndex(where: { $0.kind == .fileTray || $0.kind == .trash }) else { return false }
            items.insert(DockItem(id: WindowPinDefaults.itemID, url: Bundle.main.bundleURL, name: WindowPinDefaults.title,
                                  isRunning: false, kind: .windowPins), at: index)
        }
        return true
    }

    /// The icon holds no group name, resource or selection. Resolve the live UUID only on click.
    @discardableResult
    static func syncLaunchGroups(in items: inout [DockItem], defaults: UserDefaults) -> Bool {
        if let index = items.firstIndex(where: { $0.kind == .launchGroups }) {
            guard !defaults.launchGroupDockAvailable else { return false }
            items.remove(at: index)
        } else {
            guard defaults.launchGroupDockAvailable,
                  let index = items.firstIndex(where: { $0.opensPanel || $0.kind == .trash }) else { return false }
            items.insert(DockItem(id: LaunchGroupDock.itemID, url: Bundle.main.bundleURL,
                                  name: LaunchGroupDefaults.title, isRunning: false, kind: .launchGroups), at: index)
        }
        return true
    }

    static func items(settings: DockSettings, applications: [NSRunningApplication] = regularApplications(),
                      defaults: UserDefaults = .standard, fixed: PinSet? = nil) -> [DockItem] {
        let running = applications
            .sorted { ($0.launchDate ?? .distantPast) < ($1.launchDate ?? .distantPast) }
        let paths = running.compactMap { app -> String? in
            guard fixed != nil, let url = app.bundleURL, let id = app.bundleIdentifier,
                  fixed?.applications.contains(where: { $0.application.identifier == id && $0.url.path == url.path }) == true
            else { return nil }
            return url.path
        }
        return items(settings: settings, urls: running.compactMap(\.bundleURL),
                     runningIDs: Set(running.compactMap(\.bundleIdentifier)), defaults: defaults,
                     fixed: fixed, runningPaths: Set(paths), entries: entries)
    }

    static func items(settings: DockSettings, urls: [URL], runningIDs: Set<String>, defaults: UserDefaults,
                      fixed: PinSet? = nil, runningPaths: Set<String>? = nil,
                      entries: (String) -> [[String: Any]]) -> [DockItem] {
        var result: [DockItem] = []
        var seen = Set<String>()
        var counter = 0

        let pins = fixed == nil ? entries(PinSetDefaults.sourceKey) : []
        let fixedPaths = Set(fixed?.applications.map(\.url.path) ?? [])
        // "Show only open applications" keeps launch order and never inserts closed pins.
        let pinnedIDs = settings.staticOnly ? Set(pins.compactMap { tile($0).map { appID(for: $0.url) } }) : []
        func addApp(_ url: URL, runningOnly: Bool = false) {
            let id = appID(for: url)
            guard !fixedPaths.contains(url.path), seen.insert(id).inserted else { return }
            let isRunning = runningIDs.contains(id)
            result.append(DockItem(id: id, url: url,
                                   name: FileManager.default.displayName(atPath: url.path),
                                   isRunning: isRunning, kind: .app,
                                   runningOnly: runningOnly && isRunning && !pinnedIDs.contains(id)))
        }
        func addDivider(_ kind: DockItem.Kind, inRecentSection: Bool = false) {
            counter += 1
            result.append(DockItem(id: "divider-\(counter)", url: finderURL, name: "",
                                   isRunning: false, kind: kind, inRecentSection: inRecentSection))
        }

        // 1. Applications
        addApp(finderURL)
        if let fixed {
            // Reserve the ID even if its installation disappeared: neither a running peer nor
            // a recent installation with that ID may silently take the missing tile's place.
            let paths = runningPaths ?? Set(urls.map(\.path))
            for app in fixed.applications {
                let id = app.application.identifier
                guard seen.insert(id).inserted, app.isInstalledApp else { continue }
                result.append(DockItem(id: id, url: app.url, name: FileManager.default.displayName(atPath: app.url.path),
                                       isRunning: runningIDs.contains(id) && paths.contains(app.url.path),
                                       kind: .app, pin: app))
            }
            syncPinSeparators(in: &result, for: fixed)
        } else if !settings.staticOnly {
            for entry in pins {
                if let type = entry["tile-type"] as? String, type.contains("spacer") {
                    addDivider(.spacer)
                } else if let t = tile(entry) {
                    addApp(t.url)
                }
            }
        }
        for url in urls { addApp(url, runningOnly: true) }

        // 2. Recent apps
        if settings.includesRecentApps {
            var recents: [DockItem] = []
            for entry in entries("recent-apps") {
                guard recents.count < 3, let t = tile(entry) else { continue }
                let id = appID(for: t.url)
                guard !fixedPaths.contains(t.url.path), seen.insert(id).inserted else { continue }
                recents.append(DockItem(id: id, url: t.url,
                                        name: FileManager.default.displayName(atPath: t.url.path),
                                        isRunning: false, kind: .app, inRecentSection: true))
            }
            if !recents.isEmpty {
                addDivider(.separator, inRecentSection: true)
                result += recents
            }
        }

        // 3. Folders / files (persistent-others), then the Trash
        addDivider(.separator)
        for entry in defaults.presentationProtected ? [] : entries("persistent-others") {
            guard let t = tile(entry) else { continue }
            result.append(DockItem(id: t.url.path, url: t.url,
                                   name: t.label ?? FileManager.default.displayName(atPath: t.url.path),
                                   isRunning: false, kind: .folder))
        }
        result.append(DockItem(id: "trash", url: URL(fileURLWithPath: NSHomeDirectory() + "/.Trash"),
                               name: "Trash", isRunning: false, kind: .trash))
        syncFileTray(in: &result, defaults: defaults)
        syncWindowPins(in: &result, defaults: defaults)
        syncLaunchGroups(in: &result, defaults: defaults)
        return result
    }

    /// 只在通过安装校验的相邻固定应用之间分隔。访达不算本组第一项。
    @discardableResult
    static func syncPinSeparators(in items: inout [DockItem], for group: PinSet) -> Bool {
        var changed = false
        for i in items.indices where items[i].pin != nil {
            let visible = i > 0 && items[i - 1].pin != nil && group.separatorBefore.contains(items[i].id)
            if items[i].startsPinSection != visible {
                items[i].startsPinSection = visible
                changed = true
            }
        }
        return changed
    }

    /// Project the complete ordered model. Never destructively filter the source or its recents.
    static func contents(_ items: [DockItem], on display: String, mode: RunningItemMode,
                         sample: DockWindowCounts?, hiddenRunningIDs: Set<String> = [],
                         recentApps: RecentAppMode = .system)
        -> (items: [DockItem], counts: [String: Int]) {
        let local = mode == .local ? sample?.local[display] : nil
        let counts = (mode == .local ? local : sample?.all) ?? [:]
        guard mode == .hidden || recentApps == .hidden || local != nil || !hiddenRunningIDs.isEmpty else {
            return (items, counts)
        }
        let visible = items.filter { item in
            if item.inRecentSection { return recentApps == .system }
            guard item.runningOnly else { return true }
            // 没有可靠的窗口样本时仍遵守本屏名单，只放宽窗口位置限制。
            guard mode != .hidden, !hiddenRunningIDs.contains(item.id) else { return false }
            guard let local else { return true }
            return local[item.id] != nil || sample?.unplaced.contains(item.id) == true
        }
        return (visible, counts)
    }

    /// Project the file section *after* app filtering. A duplicate belongs to the checked
    /// selection, never to an unchecked system tile (even if the selection goes offline).
    static func addingShelf(_ shelf: ShelfFolders, to items: [DockItem], visible: Bool,
                            effectiveID: UUID? = nil) -> [DockItem] {
        guard shelf.enabled else {
            // Switching the shelf off must not turn a restricted path into an unchecked system tile.
            let reserved = Set(shelf.folders.filter { $0.scope != .all }.map(\.url.path))
            guard !reserved.isEmpty else { return items }
            return items.filter { $0.kind != .folder || !reserved.contains($0.url.path) }
        }
        var paths = Set(shelf.folders.map(\.url.path))
        var result = items.filter {
            $0.kind != .folder || (!shelf.customOnly && paths.insert($0.url.path).inserted)
        }
        guard visible, !shelf.folders.isEmpty else { return result }
        // Disambiguate names only among folders visible on this copy.
        var selected = shelf
        selected.folders.removeAll { !$0.scope.allows(effectiveID) }
        let titles = selected.titles
        let folders = selected.folders.map {
            DockItem(id: $0.url.path, url: $0.url, name: titles[$0.url] ?? $0.url.lastPathComponent,
                     isRunning: false, kind: .folder, shelf: $0)
        }
        let index = result.firstIndex { $0.kind == .folder || $0.opensPanel || $0.kind == .trash }
        result.insert(contentsOf: folders, at: index ?? result.endIndex)
        return result
    }
}

/// 缓存和副本只比较最终画面。圆点不携带原数字，隐藏没有角标。
enum IconBadge: Equatable {
    case number(String), dot

    /// 原样识别系统符号和数字，不裁剪文本，也不把圆点当作计数。
    init?(dockLabel: String) {
        if dockLabel == DockBadgeConstants.systemDot {
            self = .dot
        } else if dockLabel.range(of: DockBadgeConstants.countPattern, options: .regularExpression) != nil {
            self = .number(dockLabel)
        } else {
            return nil
        }
    }
}

extension NotificationBadgeMode {
    func badge(for label: String, includeSystemDots: Bool = defaultIncludeSystemDots) -> IconBadge? {
        guard self != .hidden, let source = IconBadge(dockLabel: label) else { return nil }
        if source == .dot { return self == .dot && includeSystemDots ? .dot : nil }
        if self == .number { return source }
        // 不转整数：保留分组、本地数字和末尾加号，也不受计数长度限制。
        return label.contains { ($0.wholeNumberValue ?? 0) > 0 } ? .dot : nil
    }
}

enum IconCache {
    private static var images: [String: NSImage] = [:]
    // Keep only the latest badge per icon and size, not one bitmap per count.
    private static var rasters: [String: (badge: IconBadge?, image: CGImage)] = [:]

    private static func key(_ item: DockItem) -> String {
        if item.shelf != nil { return ShelfFolderDefaults.key }
        if item.opensPanel { return item.id }
        if let number = item.pin?.executableFileNumber { return "\(item.url.path)#\(number)" }
        return item.kind == .trash ? (TrashState.isFull ? "trash-full" : "trash-empty") : item.url.path
    }

    static func image(for item: DockItem) -> NSImage {
        let k = key(item)
        if let img = images[k] { return img }
        let img = load(item)
        images[k] = img
        return img
    }

    private static func load(_ item: DockItem) -> NSImage {
        // A custom icon must not follow a replaced path or cache private artwork.
        if item.shelf != nil { return NSWorkspace.shared.icon(for: .folder) }
        if item.kind == .fileTray { return accessoryImage(FileTrayConstants.symbol, color: .systemBlue) }
        if item.kind == .launchGroups { return accessoryImage(LaunchGroupDock.symbol, color: .systemPurple) }
        if item.kind == .windowPins { return accessoryImage(WindowPinDefaults.symbol, color: .systemIndigo) }
        guard item.kind == .trash else { return NSWorkspace.shared.icon(forFile: item.url.path) }
        // The real Trash icons shipped with macOS; fall back to the named system images.
        let name = TrashState.isFull ? "FullTrashIcon" : "TrashIcon"
        let path = "/System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/\(name).icns"
        if let img = NSImage(contentsOfFile: path) { return img }
        if let img = NSImage(named: TrashState.isFull ? NSImage.trashFullName : NSImage.trashEmptyName) { return img }
        return NSWorkspace.shared.icon(forFile: item.url.path)
    }

    private static func accessoryImage(_ name: String, color: NSColor) -> NSImage {
        let side = FileTrayConstants.iconCanvas
        let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(paletteColors: [.white]))
        return NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            let radius = rect.width * FileTrayConstants.dropRadiusFraction
            color.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            let inset = rect.width * FileTrayConstants.symbolInset
            symbol?.draw(in: rect.insetBy(dx: inset, dy: inset))
            return true
        }
    }

    /// A bitmap rendered once at the largest size the icon can reach; the GPU scales it
    /// down while the Dock magnifies, so no redrawing is needed during animations.
    static func raster(for item: DockItem, points: CGFloat, scale: CGFloat, badge: String?) -> CGImage? {
        raster(for: item, points: points, scale: scale, mark: badge.map(IconBadge.number))
    }

    static func raster(for item: DockItem, points: CGFloat, scale: CGFloat, mark: IconBadge?) -> CGImage? {
        let px = Int((points * scale).rounded())
        let k = "\(key(item))@\(px)"
        if let cached = rasters[k], cached.badge == mark { return cached.image }
        var rect = NSRect(x: 0, y: 0, width: CGFloat(px), height: CGFloat(px))
        let base = image(for: item)
        let icon = mark.map { badged(base, badge: $0, size: rect.size) } ?? base
        guard let cg = icon.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return nil }
        rasters[k] = (mark, cg)
        return cg
    }

    private static func badged(_ icon: NSImage, badge: IconBadge, size: NSSize) -> NSImage {
        NSImage(size: size, flipped: false) { rect in
            icon.draw(in: rect)
            let height = rect.height * DockBadgeConstants.heightFraction
            guard case .number(let label) = badge else {
                let diameter = min(height, max(DockBadgeConstants.minimumDotDiameter,
                                               rect.height * DockBadgeConstants.dotFraction))
                let dot = NSRect(x: rect.maxX - diameter, y: rect.maxY - diameter, width: diameter, height: diameter)
                let inset = max(1, diameter * DockBadgeConstants.dotRingFraction)
                NSColor.white.setFill()
                NSBezierPath(ovalIn: dot).fill()
                NSColor.systemRed.setFill()
                NSBezierPath(ovalIn: dot.insetBy(dx: inset, dy: inset)).fill()
                return true
            }
            let padding = height * DockBadgeConstants.horizontalPaddingFraction
            let fontSize = height * DockBadgeConstants.fontFraction
            let font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
            let width = (label as NSString).size(withAttributes: [.font: font]).width
            let textScale = min(1, (rect.width - 2 * padding) / width)
            let text = NSAttributedString(string: label, attributes: [
                .font: NSFont.systemFont(ofSize: fontSize * textScale, weight: .semibold),
                .foregroundColor: NSColor.white
            ])
            let textSize = text.size()
            let w = min(rect.width, max(height, textSize.width + 2 * padding))
            let pill = NSRect(x: rect.maxX - w, y: rect.maxY - height, width: w, height: height)
            NSColor.systemRed.setFill()
            NSBezierPath(roundedRect: pill, xRadius: height / 2, yRadius: height / 2).fill()
            text.draw(at: NSPoint(x: pill.midX - textSize.width / 2, y: pill.midY - textSize.height / 2))
            return true
        }
    }
}

enum DockActions {
    static func runningApp(for item: DockItem) -> NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: item.id).first {
            item.matchesPin($0.bundleURL, identifier: $0.bundleIdentifier)
        }
    }

    /// `screen`: the display whose Dock copy was clicked; the app's window is brought there
    /// when it has none on that display.
    static func activate(_ item: DockItem, on screen: NSScreen? = nil) {
        switch item.kind {
        case .trash, .folder:
            guard item.shelf?.isCurrent != false else { return }
            NSWorkspace.shared.open(item.url)
        case .app:
            // Since macOS 14 (cooperative activation), NSRunningApplication.activate() called
            // from an app that is not active is accepted but silently ignored, and DockEcho is
            // never active (accessory app, non-activating panel). Going through LaunchServices
            // works in both cases and, like the real Dock, sends a "reopen" to a running app.
            guard item.installationCurrent else { return }
            let running = runningApp(for: item)
            // Target the copy that is actually running, not necessarily the one in the Dock.
            let url = item.pin?.url ?? running?.bundleURL ?? item.url
            let target = screen.flatMap { WindowMover.isActive ? $0 : nil }
            // Keep the click order across launch, reopen and retries on the same window.
            let request = MoveUndo.request(for: target)

            func open(thenBringWindow: Bool) {
                guard item.installationCurrent else { return }
                let config = NSWorkspace.OpenConfiguration()
                if item.pin != nil {
                    config.allowsRunningApplicationSubstitution = false
                    config.promptsUserIfNeeded = false
                }
                config.activates = true
                NSWorkspace.shared.openApplication(at: url, configuration: config) { app, _ in
                    DispatchQueue.main.async {
                        // LaunchServices only brings the key window forward. Now that the app
                        // is active, this request is honored: bring all its windows, like the
                        // real Dock.
                        guard item.matchesPin(app?.bundleURL, identifier: app?.bundleIdentifier) else { return }
                        app?.activate(options: [.activateAllWindows])
                        guard thenBringWindow, let target, let pid = app?.processIdentifier else { return }
                        WindowMover.bringWhenReady(pid: pid, to: target, request: request)
                    }
                }
            }

            if let running {
                running.unhide()
                guard let target else { return open(thenBringWindow: false) }
                // Move (or raise) the window before activating, so the focus does not jump
                // to the other display.
                WindowMover.place(pid: running.processIdentifier, on: target, request: request) { outcome in
                    open(thenBringWindow: outcome.shouldRetry)
                }
            } else {
                NotificationCenter.default.post(name: .dockBounce, object: item.id)
                open(thenBringWindow: target != nil)
            }
        case .launchGroups, .windowPins, .fileTray, .separator, .spacer:
            // The tray, pinned-window list and launch groups belong to the copy, not LaunchServices.
            break
        }
    }
}
