import Combine
import Foundation

/// The status menu and the settings page share the live controller's preferences.
final class PreviewPreferences: ObservableObject {
    private typealias Key = PreviewDefaults
    private let defaults: UserDefaults
    var onEnabledChange: ((Bool) -> Void)?
    var onPanelInvalidation: (() -> Void)?
    var onHoverInvalidation: (() -> Void)?

    @Published var enabled: Bool {
        didSet {
            guard enabled != oldValue else { return }
            defaults.set(enabled, forKey: Key.enabled)
            onEnabledChange?(enabled)
        }
    }
    @Published var delay: TimeInterval { didSet { defaults.savePreviewValue(delay, forKey: Key.delay) } }
    @Published var skipSingle: Bool { didSet { defaults.savePreviewValue(skipSingle, forKey: Key.skipSingle) } }
    @Published var scope: PreviewScope {
        didSet {
            guard scope != oldValue else { return }
            defaults.savePreviewValue(scope.rawValue, forKey: Key.scope)
            onPanelInvalidation?()
        }
    }
    @Published var mode: PreviewMode { didSet { defaults.savePreviewValue(mode.rawValue, forKey: Key.mode) } }
    @Published var size: PreviewSize { didSet { defaults.savePreviewValue(size.rawValue, forKey: Key.size) } }
    @Published var sort: PreviewSort { didSet { defaults.savePreviewValue(sort.rawValue, forKey: Key.sort) } }
    @Published var minimizedLast: Bool { didSet { defaults.savePreviewValue(minimizedLast, forKey: Key.minimizedLast) } }
    @Published var magnify: Bool {
        didSet {
            guard magnify != oldValue else { return }
            defaults.savePreviewValue(magnify, forKey: Key.magnify)
            onPanelInvalidation?()
        }
    }
    @Published var refreshZoom: Bool {
        didSet {
            guard refreshZoom != oldValue else { return }
            defaults.savePreviewValue(refreshZoom, forKey: Key.refreshZoom)
            onPanelInvalidation?()
        }
    }
    @Published var zoomRefreshRate: PreviewRefreshRate {
        didSet {
            guard zoomRefreshRate != oldValue else { return }
            defaults.savePreviewValue(zoomRefreshRate.rawValue, forKey: Key.zoomRefreshRate)
            onPanelInvalidation?()
        }
    }
    @Published var minimizeEnabled: Bool {
        didSet {
            guard minimizeEnabled != oldValue else { return }
            defaults.savePreviewValue(minimizeEnabled, forKey: Key.minimizeEnabled)
            onPanelInvalidation?()
        }
    }
    @Published var minimizeVisibility: PreviewMinimizeVisibility {
        didSet {
            guard minimizeVisibility != oldValue else { return }
            defaults.savePreviewValue(minimizeVisibility.rawValue, forKey: Key.minimizeVisibility)
            onPanelInvalidation?()
        }
    }
    @Published var showCrossDisplayActions: Bool {
        didSet {
            guard showCrossDisplayActions != oldValue else { return }
            defaults.savePreviewValue(showCrossDisplayActions, forKey: Key.showCrossDisplayActions)
            onHoverInvalidation?()
        }
    }
    @Published var originalFirst: Bool {
        didSet {
            defaults.savePreviewValue(originalFirst, forKey: Key.originalFirst)
            if originalFirst != oldValue { onHoverInvalidation?() }
        }
    }

    @Published var pairEnabled: Bool { didSet { defaults.set(pairEnabled, forKey: Key.pairEnabled) } }
    @Published var pairSide: PairSide { didSet { defaults.savePreviewValue(pairSide.rawValue, forKey: Key.pairSide) } }
    @Published var pairRatio: PairRatio { didSet { defaults.savePreviewValue(pairRatio.rawValue, forKey: Key.pairRatio) } }

    @Published var windowPinsEnabled: Bool {
        didSet { defaults.set(windowPinsEnabled, forKey: WindowPinDefaults.enabled) }
    }
    @Published var windowPinsOnCopies: Bool {
        didSet { defaults.set(windowPinsOnCopies, forKey: WindowPinDefaults.onCopies) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        pairEnabled = defaults.bool(forKey: Key.pairEnabled)
        pairSide = defaults.string(forKey: Key.pairSide).flatMap(PairSide.init) ?? Key.defaultPairSide
        pairRatio = defaults.string(forKey: Key.pairRatio).flatMap(PairRatio.init) ?? Key.defaultPairRatio
        windowPinsEnabled = defaults.windowPinsEnabled
        windowPinsOnCopies = defaults.windowPinsOnCopies
        enabled = defaults.object(forKey: Key.enabled) as? Bool ?? Key.enabledByDefault
        let seconds = defaults.object(forKey: Key.delay) as? TimeInterval
        delay = Key.delays.first { $0 == seconds } ?? Key.delaySeconds
        skipSingle = defaults.bool(forKey: Key.skipSingle)
        scope = defaults.string(forKey: Key.scope).flatMap(PreviewScope.init) ?? Key.defaultScope
        mode = defaults.string(forKey: Key.mode).flatMap(PreviewMode.init) ?? Key.defaultMode
        size = PreviewSize(rawValue: defaults.integer(forKey: Key.size)) ?? Key.defaultSize
        sort = defaults.string(forKey: Key.sort).flatMap(PreviewSort.init) ?? Key.defaultSort
        minimizedLast = defaults.object(forKey: Key.minimizedLast) as? Bool ?? false
        magnify = defaults.bool(forKey: Key.magnify)
        refreshZoom = defaults.object(forKey: Key.refreshZoom) as? Bool ?? false
        zoomRefreshRate = PreviewRefreshRate(rawValue: defaults.integer(forKey: Key.zoomRefreshRate)) ?? Key.defaultZoomRate
        minimizeEnabled = defaults.object(forKey: Key.minimizeEnabled) as? Bool ?? false
        minimizeVisibility = defaults.string(forKey: Key.minimizeVisibility).flatMap(PreviewMinimizeVisibility.init) ?? .hover
        showCrossDisplayActions = defaults.object(forKey: Key.showCrossDisplayActions) as? Bool
            ?? Key.crossDisplayActionsByDefault
        originalFirst = defaults.bool(forKey: Key.originalFirst)
    }

    func shouldShow(windowCount: Int) -> Bool {
        enabled && windowCount > (skipSingle ? 1 : 0)
    }

    func useOriginalDisplay(option: Bool) -> Bool { originalFirst != option }
}

extension UserDefaults {
    /// Import verifies storage first. Publishing that value to a live model must
    /// not perform a second write or notify every defaults observer again.
    func savePreviewValue<Value: Equatable>(_ value: Value, forKey key: String) {
        if object(forKey: key) as? Value != value { set(value, forKey: key) }
    }
}
