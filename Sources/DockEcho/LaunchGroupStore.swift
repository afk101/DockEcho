import AppKit
import Combine

extension UserDefaults {
    var launchGroupsAvailable: Bool {
        !presentationProtected && (object(forKey: LaunchGroupDefaults.enabledKey) as? Bool ?? LaunchGroupDefaults.enabled)
    }
}

struct LaunchGroup: Codable, Equatable, Identifiable {
    struct Entry: Codable, Equatable, Identifiable {
        var id = UUID()
        var target: LaunchTarget
        var checked = true
    }

    var id = UUID()
    var name: String
    var entries = [Entry]()
}

@MainActor
final class LaunchGroupStore: ObservableObject {
    enum Action: Equatable { case checked, retry, single(UUID) }
    enum Status: Equatable {
        case opening(UUID), confirmed, failed(LaunchIssue)

        var isOpening: Bool {
            if case .opening = self { return true }
            return false
        }
        var didFail: Bool {
            if case .failed = self { return true }
            return false
        }
    }

    private struct Catalog: Codable {
        var groups = [LaunchGroup]()
        var selection: UUID?

        var isValid: Bool {
            let ids = groups.map(\.id)
            let entries = groups.flatMap(\.entries).map(\.id)
            return Set(ids).count == ids.count && Set(entries).count == entries.count
                && (selection.map(ids.contains) ?? groups.isEmpty)
        }
    }

    let defaults: UserDefaults
    private var protection: AnyCancellable?
    private let submit: ApplicationTarget.Submit
    private var last: (group: UUID, action: Action, time: TimeInterval)?
    private var selectionIndex: Int? { groups.firstIndex { $0.id == catalog.selection } }
    @Published private var catalog = Catalog() {
        didSet {
            if let data = try? JSONEncoder().encode(catalog) { defaults.set(data, forKey: LaunchGroupDefaults.catalogKey) }
        }
    }
    @Published private(set) var status = [UUID: Status]()
    private(set) var unreadable = false
    var groups: [LaunchGroup] { catalog.groups }
    var selected: LaunchGroup? { selectionIndex.map { groups[$0] } }
    var enabled: Bool { defaults.launchGroupsAvailable }

    init(defaults: UserDefaults, submit: @escaping ApplicationTarget.Submit = ApplicationTarget.workspace) {
        self.defaults = defaults
        self.submit = submit
        protection = NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification, object: defaults)
            .sink { [weak self] _ in
                guard let self, self.defaults.presentationProtected else { return }
                self.status.removeAll()
                self.last = nil
            }
        guard let stored = defaults.object(forKey: LaunchGroupDefaults.catalogKey) else { return }
        guard let data = stored as? Data, let loaded = try? JSONDecoder().decode(Catalog.self, from: data),
              loaded.isValid else { unreadable = true; return }
        catalog = loaded
    }

    func create() {
        guard enabled, !unreadable else { return }
        let base = LaunchGroupDefaults.newGroup
        var name = base
        var suffix = 1
        while groups.contains(where: { $0.name == name }) {
            suffix += 1
            name = "\(base) \(suffix)"
        }
        let group = LaunchGroup(name: name)
        catalog = Catalog(groups: groups + [group], selection: group.id)
    }

    func select(_ id: UUID) {
        guard enabled, groups.contains(where: { $0.id == id }) else { return }
        catalog.selection = id
    }

    @discardableResult
    func rename(_ id: UUID, to proposed: String) -> Bool {
        let name = proposed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !defaults.presentationProtected, let index = groups.firstIndex(where: { $0.id == id }), !name.isEmpty,
              !name.contains(where: \.isNewline), !groups.contains(where: { $0.id != id && $0.name == name })
        else { return false }
        if groups[index].name != name { catalog.groups[index].name = name }
        return true
    }

    func delete(_ id: UUID) {
        guard !defaults.presentationProtected, let group = selected, group.id == id else { return }
        let remaining = groups.filter { $0.id != id }
        catalog = Catalog(groups: remaining, selection: remaining.first?.id)
        for entry in group.entries { status[entry.id] = nil }
    }

    func add(_ target: LaunchTarget, to id: UUID) throws {
        guard enabled, let i = selectionIndex, groups[i].id == id else { return }
        guard !groups[i].entries.contains(where: { $0.target.url.path == target.url.path })
        else { throw LaunchIssue.duplicate }
        catalog.groups[i].entries.append(.init(target: target))
    }

    func remove(_ id: UUID) {
        guard !defaults.presentationProtected, let i = selectionIndex, groups[i].entries.contains(where: { $0.id == id }) else { return }
        catalog.groups[i].entries.removeAll { $0.id == id }
        status[id] = nil
    }

    func setChecked(_ value: Bool, for id: UUID) {
        guard !defaults.presentationProtected, let i = selectionIndex, let j = groups[i].entries.firstIndex(where: { $0.id == id }) else { return }
        catalog.groups[i].entries[j].checked = value
    }

    func changeApplication(for id: UUID, to url: URL) throws {
        guard enabled, let i = selectionIndex, let j = groups[i].entries.firstIndex(where: { $0.id == id }) else { return }
        let updated = try groups[i].entries[j].target.changingApplication(to: url)
        catalog.groups[i].entries[j].target = updated
        status[id] = nil
    }

    func candidates(_ action: Action) -> [LaunchGroup.Entry] {
        guard let group = selected else { return [] }
        return group.entries.filter { item in
            switch action {
            case .checked: return item.checked
            case .retry: return item.checked && status[item.id]?.didFail == true
            case .single(let id): return id == item.id
            }
        }
    }

    /// Only button actions enter here. Retained controls from a previous group cannot launch its replacement.
    func open(_ action: Action, in group: UUID) {
        guard enabled, selected?.id == group else { return }
        let items = candidates(action)
        guard !items.isEmpty, !items.contains(where: { status[$0.id]?.isOpening == true }) else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if let last, last.group == group, last.action == action, now - last.time < NSEvent.doubleClickInterval { return }
        last = (group, action, now)
        let batch = UUID()
        for item in items { status[item.id] = .opening(batch) }
        // Launch Services can reply after entry *and* exit. Retire the batch before
        // rechecking local document or installation identities, not just before drawing.
        for item in items {
            guard enabled, status[item.id] == .opening(batch) else { break }
            item.target.open(submit: currentSubmission(item.id, batch: batch)) { [weak self] issue in
                DispatchQueue.main.async { self?.finish(item.id, batch: batch, issue: issue) }
            }
        }
        let ids = items.map(\.id)
        DispatchQueue.main.asyncAfter(deadline: .now() + LaunchGroupDefaults.callbackTimeout) { [weak self] in
            for id in ids { self?.finish(id, batch: batch, issue: .timeout) }
        }
    }

    private func currentSubmission(_ id: UUID, batch: UUID) -> ApplicationTarget.Submit {
        { [weak self, submit] urls, app, config, reply in
            submit(urls, app, config) { actual, identifier, error in
                DispatchQueue.main.async {
                    guard self?.status[id] == .opening(batch) else { return }
                    reply(actual, identifier, error)
                }
            }
        }
    }

    private func finish(_ id: UUID, batch: UUID, issue: LaunchIssue?) {
        guard status[id] == .opening(batch) else { return }
        status[id] = issue.map(Status.failed) ?? .confirmed
    }
}
