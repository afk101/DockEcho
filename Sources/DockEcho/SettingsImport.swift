import Combine
import Foundation

extension PortableSetting {
    var group: TransferGroup {
        switch self {
        case .theme, .opacity, .radius, .counts: return .appearance
        case .gesture: return .gestures
        case .folderDelay, .folderSort, .dragDelay: return .files
        case .shortcut: return .shortcuts
        default: return .windows
        }
    }
}

struct TransferChange: Identifiable {
    let incoming: PortableSetting
    let current: PortableSetting?
    var id: String { incoming.id }
    var differs: Bool { incoming != current }
}

/// One immutable file selection, never a path reopened when the user confirms.
@MainActor
final class SettingsImport: ObservableObject {
    private let settings: DockEchoSettings
    private let request: PresentationRequest
    private let baseline: [PortableSetting]
    private let rawAppearance: Data?
    private var defaults: UserDefaults { settings.controller.defaults }
    private var active = true
    private var submitted = false
    private(set) var rows: [TransferChange]
    @Published private(set) var selected = Set<String>()
    @Published private(set) var results: [String: TransferResult]?
    var differences: [TransferChange] { rows.filter(\.differs) }
    private var current: Bool { active && request.isCurrent && !settings.privacy.presentationProtected }

    init(archive: SettingsArchive, settings: DockEchoSettings) {
        self.settings = settings
        request = settings.privacy.presentationRequest()
        let defaults = settings.controller.defaults
        let local = PortableSetting.snapshot(defaults)
        baseline = local
        rawAppearance = defaults.data(forKey: DisplayPreferenceConstants.appearanceKey)
        rows = archive.items.map { item in
            TransferChange(incoming: item, current: local.first { $0.id == item.id })
        }
    }

    func select(_ ids: Set<String>, on: Bool) {
        guard current, !submitted else { return }
        if on { selected.formUnion(ids.intersection(differences.map(\.id))) }
        else { selected.subtract(ids) }
    }

    func discard() {
        active = false
        rows = []
        selected = []
        results = nil
    }

    func confirm() {
        guard current, !submitted, !selected.isEmpty else { return }
        submitted = true
        let fresh = baseline == PortableSetting.snapshot(defaults)
        let chosen = differences.filter { selected.contains($0.id) }
        let appearance = chosen.filter { $0.incoming.group == .appearance }
        var report: [String: TransferResult] = [:]
        for row in rows {
            guard current else { return }
            if !row.differs { report[row.id] = .unchanged }
            else if !selected.contains(row.id) { report[row.id] = .notSelected }
            else if !fresh { report[row.id] = .stale }
            else if row.incoming.group == .appearance {
                if report[row.id] == nil {
                    let result = saveAppearance(appearance)
                    for field in appearance { report[field.id] = result }
                }
            } else {
                report[row.id] = save(row, chosen: chosen)
            }
        }
        if current { results = report }
    }

    // All four rows share one plist. Never replace it from another machine or
    // overwrite fields that this version cannot preserve.
    private func saveAppearance(_ fields: [TransferChange]) -> TransferResult {
        let key = DisplayPreferenceConstants.appearanceKey
        guard rawAppearance == defaults.data(forKey: key) else { return .stale }
        var appearance = DockAppearance.load(defaults: defaults)
        if let raw = defaults.object(forKey: key) {
            guard let data = raw as? Data,
                  let values = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  Set(values.keys).isSubset(of: [TransferFormat.theme, TransferFormat.opacity,
                                                   TransferFormat.radius, TransferFormat.counts]),
                  (try? PropertyListDecoder().decode(DockAppearance.self, from: data)) == appearance
            else { return .stale }
        }
        for row in fields {
            switch row.incoming {
            case .theme(let value): appearance.theme = value
            case .opacity(let value): appearance.opacity = value
            case .radius(let value): appearance.cornerRadius = value
            case .counts(let value): appearance.showsWindowCounts = value
            default: return .failed
            }
        }
        appearance.save(defaults: defaults)
        return DockAppearance.load(defaults: defaults) == appearance ? .applied : .failed
    }

    private func save(_ row: TransferChange, chosen: [TransferChange]) -> TransferResult {
        guard PortableSetting.snapshot(defaults).first(where: { $0.id == row.id }) == row.current
        else { return .stale }
        let windows = settings.previews
        switch row.incoming {
        case .gesture(let gesture, let value): defaults.set(value.rawValue, forKey: gesture.rawValue)
        case .delay(let value): windows.delay = value
        case .skipSingle(let value): windows.skipSingle = value
        case .mode(let value): windows.mode = value
        case .size(let value): windows.size = value
        case .sort(let value): windows.sort = value
        case .originalFirst(let value): windows.originalFirst = value
        case .side(let value): windows.pairSide = value
        case .folderDelay(let value): settings.folders.delay = value
        case .folderSort(let value): settings.folders.sort = value
        case .dragDelay(let value): defaults.set(value, forKey: DragWindowDefaults.delay)
        case .shortcut(let action, let choice):
            return saveShortcut(action, choice, chosen: chosen)
        case .theme, .opacity, .radius, .counts: return .failed
        }
        return PortableSetting.snapshot(defaults).contains(row.incoming) ? .applied : .failed
    }

    private func saveShortcut(_ action: ShortcutAction, _ choice: ShortcutPreference,
                              chosen: [TransferChange]) -> TransferResult {
        // Avoid order-dependent results if two selected rows request the same key.
        for item in chosen.map(\.incoming) + baseline {
            if case let .shortcut(other, value) = item, other != action, value.key == choice.key {
                return .conflict
            }
        }
        let manager = settings.system.shortcuts
        guard manager.canRecord(action) else { return .inactive }
        return manager.importChoice(choice, for: action) {
            guard self.current else { return false }
            if action == .openFileTray && !self.defaults.fileTrayAvailable { return false }
            if action == .openWindowSearch && !self.defaults.windowSearchEnabled { return false }
            for command in TransferFormat.shortcuts {
                let raw = self.defaults.object(forKey: command.rawValue)
                if let raw {
                    guard let data = raw as? Data,
                          let stored = try? JSONDecoder().decode(ShortcutPreference.self, from: data),
                          stored == manager.choices[command] else { return false }
                } else if manager.choices[command] != nil {
                    return false
                }
            }
            return true
        }
    }
}
