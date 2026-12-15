import AppKit
import Combine

struct PreviewPrivacyDisplay: Identifiable, Equatable {
    let id: String
    let name: String
    let frame: NSRect
    var mirrored = false

    static func connected(checkMirrors: Bool) -> [Self] {
        NSScreen.screens.map { screen in
            let id = ScreenGeometry.displayID(screen)
            return Self(id: ScreenGeometry.displayKey(screen), name: screen.localizedName, frame: screen.frame,
                        mirrored: checkMirrors && (CGDisplayIsInMirrorSet(id) != 0 || CGDisplayIsInHWMirrorSet(id) != 0))
        }
    }
}

struct PreviewPrivacyPolicy {
    let rules: PreviewPrivacyRules
    let displays: [PreviewPrivacyDisplay]

    private func protected(_ display: PreviewPrivacyDisplay) -> Bool {
        rules.excludedDisplays.contains(display.id) || (rules.hideMirrors && display.mirrored)
    }

    /// Folder previews also use this check, without an application ID.
    func allowsPanel(on key: String, bundleID: String? = nil, frame: NSRect? = nil) -> Bool {
        guard !rules.blocksPreviews,
              !rules.excludedApps.contains(where: { $0 == bundleID }),
              let destination = displays.first(where: { $0.id == key }), !protected(destination) else { return false }
        guard let frame else { return true }
        return destination.frame.contains(frame) && !displays.contains { protected($0) && $0.frame.intersects(frame) }
    }

    /// Never use the nearest display or the largest overlap as a privacy boundary.
    func allowsSource(_ frame: @autoclosure () -> NSRect?) -> Bool {
        guard !rules.blocksPreviews else { return false }
        guard rules.checkSources else { return true }
        guard let frame = frame(), !frame.isEmpty else { return false }
        let touched = displays.filter { $0.frame.intersects(frame) }
        return !touched.isEmpty && !touched.contains(where: protected)
    }
}

struct PreviewPrivacyRules: Equatable {
    private typealias Key = PreviewPrivacyKeys
    let presentationProtected: Bool
    let paused: Bool
    let hideMirrors: Bool
    let excludedApps: [String]
    let excludedDisplays: [String]
    let invalidLists: Bool
    var blocksPreviews: Bool { presentationProtected || paused || invalidLists }
    var checkSources: Bool { !excludedDisplays.isEmpty || hideMirrors }

    init(_ defaults: UserDefaults) {
        presentationProtected = defaults.presentationProtected
        paused = defaults.bool(forKey: Key.paused)
        hideMirrors = defaults.bool(forKey: Key.mirrors)
        let apps = Self.list(Key.applications, in: defaults)
        let displays = Self.list(Key.displays, in: defaults)
        invalidLists = apps == nil || displays == nil
        excludedApps = apps ?? []
        excludedDisplays = displays ?? []
    }

    static func list(_ key: String, in defaults: UserDefaults) -> [String]? {
        guard let ids = (defaults.object(forKey: key) ?? []) as? [String] else { return nil }
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }
    }
}

/// Shared by the live preview controller and settings. Menu writes use the same defaults object.
final class PreviewPrivacy: ObservableObject {
    private typealias Key = PreviewPrivacyKeys
    private let defaults: UserDefaults
    private let screens: (Bool) -> [PreviewPrivacyDisplay]
    private var observers = [NSObjectProtocol]()
    @Published private(set) var rules: PreviewPrivacyRules
    // 仅限制窗口图像，不改变底图、选窗、搜索等共用的面板规则。nil 表示名单损坏。
    @Published private(set) var titleOnlyApps: [String]?
    let invalidated = PassthroughSubject<Void, Never>()
    // Unlike a preview exclusion, this only invalidates consumers of screen pixels.
    private var captureDisabled: Bool
    let captureChanged = PassthroughSubject<Void, Never>()
    let presentationChanged = PassthroughSubject<Bool, Never>()

    init(defaults: UserDefaults, screens: @escaping (Bool) -> [PreviewPrivacyDisplay] = PreviewPrivacyDisplay.connected) {
        self.defaults = defaults
        self.screens = screens
        rules = PreviewPrivacyRules(defaults)
        titleOnlyApps = PreviewPrivacyRules.list(Key.titleOnlyApplications, in: defaults)
        captureDisabled = defaults.noScreenCapture
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UserDefaults.didChangeNotification, object: defaults,
                                            queue: .main) { [weak self] _ in self?.reload() })
        observers.append(center.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                            object: nil, queue: .main) { [weak self] _ in
            self?.invalidated.send()
            self?.objectWillChange.send()
        })
    }

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    func presentationRequest() -> PresentationRequest { PresentationRequest(defaults: defaults) }

    func policy() -> PreviewPrivacyPolicy {
        PreviewPrivacyPolicy(rules: rules, displays: presentationProtected ? [] : screens(rules.hideMirrors))
    }

    /// A separate overlay, never a write to the pause toggle or the saved exclusion lists.
    var presentationProtected: Bool {
        get { rules.presentationProtected }
        set { store(newValue, key: Key.presentation) }
    }

    var noScreenCapture: Bool {
        get { captureDisabled }
        set { store(newValue, key: Key.noScreenCapture) }
    }

    var paused: Bool {
        get { rules.paused }
        set { store(newValue, key: Key.paused) }
    }

    var hideMirrors: Bool {
        get { rules.hideMirrors }
        set { store(newValue, key: Key.mirrors) }
    }

    func excludeApp(_ id: String, _ excluded: Bool) { update(id, excluded, key: Key.applications) }
    func excludeDisplay(_ key: String, _ excluded: Bool) { update(key, excluded, key: Key.displays) }

    var restrictedApps: [String] {
        Set(rules.excludedApps).union(titleOnlyApps ?? []).sorted()
    }

    func appMode(for id: String) -> PreviewAppMode {
        if rules.excludedApps.contains(id) { return .excluded }
        return titleOnlyApps?.contains(id) == false ? .standard : .titlesOnly
    }

    func allowsWindowImages(for id: String) -> Bool {
        !noScreenCapture && !rules.blocksPreviews && appMode(for: id) == .standard
    }

    func setAppMode(_ mode: PreviewAppMode, for id: String) {
        guard !rules.invalidLists, titleOnlyApps != nil else { return }
        // 两个键会分别触发观察者。先加新限制，再解除旧限制，避免短暂恢复取图。
        if mode == .excluded { excludeApp(id, true) }
        update(id, mode == .titlesOnly, key: Key.titleOnlyApplications)
        if mode != .excluded { excludeApp(id, false) }
    }

    private func update(_ id: String, _ excluded: Bool, key: String) {
        guard !id.isEmpty, var ids = (defaults.object(forKey: key) ?? []) as? [String] else { return }
        if excluded {
            guard !ids.contains(id) else { return }
            ids.append(id)
        } else {
            guard ids.contains(id) else { return }
            ids.removeAll { $0 == id }
        }
        store(ids, key: key)
    }

    private func store(_ value: Any, key: String) {
        defaults.set(value, forKey: key)
        reload()
    }

    private func reload() {
        let latest = PreviewPrivacyRules(defaults)
        let titles = PreviewPrivacyRules.list(Key.titleOnlyApplications, in: defaults)
        if titles != titleOnlyApps { titleOnlyApps = titles }
        let disabled = defaults.noScreenCapture
        let captureChange = disabled != captureDisabled
        if captureChange {
            objectWillChange.send()
            captureDisabled = disabled
            Permissions.clearRecordingHistory()
        }
        if latest != rules {
            let changed = latest.presentationProtected != rules.presentationProtected
            rules = latest
            invalidated.send()
            if changed { presentationChanged.send(presentationProtected) }
        }
        if captureChange { captureChanged.send() }
    }
}
