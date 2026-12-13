import Combine
import Foundation

/// Reuse the launch group's package + executable identity, never its open action.
extension LaunchTarget {
    var isInstalledApp: Bool {
        kind == .application && (try? LaunchTarget(.application, url: url)) == self
    }
}

struct PinSet: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var applications = [LaunchTarget]()

    var missing: Set<String> {
        Set(applications.filter { !$0.isInstalledApp }.map(\.application.identifier))
    }

    var valid: Bool {
        guard !name.isEmpty, name.count <= PinSetDefaults.nameLimit, name != PinSetDefaults.system,
              name == name.trimmingCharacters(in: .whitespacesAndNewlines),
              name.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil else { return false }
        var paths = Set<String>(), ids = Set<String>()
        for app in applications {
            let id = app.application.identifier
            guard app.kind == .application, app.url == app.application.url, !id.isEmpty,
                  id != TrashMenuConstants.finderID, app.url.isFileURL, app.url.host?.isEmpty != false,
                  app.url.path.hasPrefix("/"), app.url.pathExtension.lowercased() == "app",
                  paths.insert(app.url.path).inserted, ids.insert(id).inserted else { return false }
        }
        return true
    }
}

@MainActor
final class PinSetStore: ObservableObject {
    private struct Catalog: Codable, Equatable {
        var enabled = false
        var groups = [PinSet]()
        var selection: UUID? // nil explicitly follows the system, even with saved groups.

        var valid: Bool {
            let ids = Set(groups.map(\.id))
            return ids.count == groups.count && Set(groups.map(\.name)).count == groups.count
                && groups.allSatisfy(\.valid) && (selection.map(ids.contains) ?? true)
        }
    }

    let defaults: UserDefaults
    /// Notify menus after readback. Only a change to the effective strip invalidates a hover.
    let changed = PassthroughSubject<Bool, Never>()
    @Published private var catalog = Catalog()
    @Published private(set) var issue: PinSetIssue?
    @Published private var missingByGroup = [UUID: Set<String>]()
    private var displayOverrides = Set<UUID>()
    private var saved: Data?
    private var check: Task<Void, Never>?

    var groups: [PinSet] { catalog.groups }
    var enabled: Bool { catalog.enabled }
    var selected: PinSet? { groups.first { $0.id == catalog.selection } }
    var active: PinSet? { enabled ? selected : nil }
    var canSwitch: Bool { enabled && !defaults.presentationProtected }
    var missing: Set<String> { active.flatMap { missingByGroup[$0.id] } ?? [] }

    /// A deleted group follows global, even if a new group reuses its name.
    func overrideGroup(for display: DisplayPreferences) -> PinSet? {
        guard enabled, let id = display.pinSetID else { return nil }
        return groups.first { $0.id == id }
    }

    /// nil means use the system pins. An empty custom set still overrides them.
    func effective(for display: DisplayPreferences) -> PinSet? {
        overrideGroup(for: display) ?? active
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        guard let raw = defaults.object(forKey: PinSetDefaults.key) else { return }
        guard let data = raw as? Data, data.count <= PinSetDefaults.maximumBytes,
              let stored = try? JSONDecoder().decode(Catalog.self, from: data), stored.valid else {
            issue = .damaged
            return
        }
        saved = data
        catalog = stored
        resetInstallationCheck()
    }

    func setEnabled(_ enabled: Bool) {
        var next = catalog
        next.enabled = enabled
        save(next)
    }

    func create() {
        guard canSwitch else { return }
        let base = PinSetDefaults.newGroup
        var name = base, suffix = 1
        while groups.contains(where: { $0.name == name }) {
            suffix += 1
            name = "\(base) \(suffix)"
        }
        let group = PinSet(name: name)
        save(Catalog(enabled: true, groups: groups + [group], selection: group.id))
    }

    func select(_ id: UUID?) {
        guard canSwitch, id == nil || groups.contains(where: { $0.id == id }) else { return }
        var next = catalog
        next.selection = id
        save(next)
    }

    func delete(_ id: UUID) {
        guard canSwitch, selected?.id == id else { return }
        save(Catalog(enabled: true, groups: groups.filter { $0.id != id }, selection: nil))
    }

    func rename(_ id: UUID, to proposed: String) {
        guard canSwitch, let i = groups.firstIndex(where: { $0.id == id }) else { return }
        var next = catalog
        next.groups[i].name = proposed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard next.valid else { issue = .invalidName; return }
        save(next)
    }

    func add(_ url: URL, to id: UUID) {
        guard canSwitch, let group = selected, group.id == id else { return }
        guard let app = try? LaunchTarget(.application, url: url) else { issue = .application; return }
        guard !group.applications.contains(where: {
            $0.url.path == app.url.path || $0.application.identifier == app.application.identifier
        }) else { issue = .duplicate; return }
        edit(id) { $0.append(app) }
    }

    func remove(_ app: LaunchTarget, from id: UUID) {
        edit(id) { $0.removeAll { $0 == app } }
    }

    func move(_ app: LaunchTarget, in id: UUID, up: Bool) {
        edit(id) { apps in
            guard let index = apps.firstIndex(of: app) else { return }
            let other = index + (up ? -1 : 1)
            if apps.indices.contains(other) { apps.swapAt(index, other) }
        }
    }

    private func edit(_ id: UUID, change: (inout [LaunchTarget]) -> Void) {
        guard canSwitch, catalog.selection == id, let i = groups.firstIndex(where: { $0.id == id }) else { return }
        var next = catalog
        change(&next.groups[i].applications)
        save(next)
    }

    private func save(_ next: Catalog) {
        guard !defaults.presentationProtected, issue != .damaged else { return }
        guard next != catalog else { issue = nil; return }
        let key = PinSetDefaults.key
        let raw = defaults.object(forKey: key)
        guard !defaults.objectIsForced(forKey: key), (raw == nil || raw is Data), raw as? Data == saved,
              next.valid, let data = try? JSONEncoder().encode(next),
              data.count <= PinSetDefaults.maximumBytes else { issue = .write; return }
        defaults.set(data, forKey: key)
        guard defaults.synchronize(), defaults.data(forKey: key) == data else {
            if defaults.data(forKey: key) == data { defaults.set(saved, forKey: key) }
            issue = .write
            return
        }
        let previous = active
        let enabledChanged = enabled != next.enabled
        saved = data
        catalog = next
        issue = nil
        // Enabling overrides can change copies even when the global choice stays system.
        let stripChanged = enabledChanged || previous?.id != active?.id || previous?.applications != active?.applications
        if stripChanged { resetInstallationCheck() }
        changed.send(stripChanged)
    }

    func trackDisplayOverrides(_ ids: Set<UUID>) {
        guard ids != displayOverrides else { return }
        displayOverrides = ids
        // Existing strips are cached. Don't acknowledge a replacement before the next tick repaints it.
        resetInstallationCheck(preserving: missingByGroup)
    }

    /// Different groups can pin different installations with the same bundle identifier.
    private var monitoredGroups: [UUID: PinSet] {
        guard enabled else { return [:] }
        let used = groups.filter { $0.id == catalog.selection || displayOverrides.contains($0.id) }
        return Dictionary(uniqueKeysWithValues: used.map { ($0.id, $0) })
    }

    private func resetInstallationCheck(preserving known: [UUID: Set<String>] = [:]) {
        check?.cancel()
        check = nil
        missingByGroup = monitoredGroups.mapValues { known[$0.id] ?? $0.missing }
    }

    /// Piggyback on the existing preference tick. An old group's result cannot repaint its successor.
    func checkInstallations() {
        guard check == nil, canSwitch else { return }
        let monitored = monitoredGroups
        guard monitored.values.contains(where: { !$0.applications.isEmpty }) else { return }
        check = Task { [weak self] in
            let result = await Task.detached(priority: .utility) { monitored.mapValues(\.missing) }.value
            guard !Task.isCancelled, let self else { return }
            self.check = nil
            guard self.canSwitch, result != self.missingByGroup else { return }
            self.missingByGroup = result
            self.changed.send(true)
        }
    }
}
