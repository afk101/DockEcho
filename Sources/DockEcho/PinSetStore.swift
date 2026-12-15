import Combine
import Foundation

/// Reuse the launch group's package + executable identity, never its open action.
extension LaunchTarget {
    var isInstalledApp: Bool {
        kind == .application && LaunchTarget(copyApplication: url) == self
    }
}

struct PinSet: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var applications = [LaunchTarget]()
    // 应用标识在组内唯一。分隔跟随该项移动，不能按显示位置或跨组匹配。
    var separatorBefore = Set<String>()

    var missing: Set<String> {
        Set(applications.filter { !$0.isInstalledApp }.map(\.application.identifier))
    }

    func contains(_ app: LaunchTarget) -> Bool {
        applications.contains { $0.url.path == app.url.path || $0.application.identifier == app.application.identifier }
    }

    static func validName(_ name: String) -> Bool {
        !name.isEmpty && name.count <= PinSetDefaults.nameLimit && name != PinSetDefaults.system
            && name == name.trimmingCharacters(in: .whitespacesAndNewlines)
            && name.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil
    }

    var valid: Bool {
        guard Self.validName(name) else { return false }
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

extension PinSet {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        applications = try values.decode([LaunchTarget].self, forKey: .applications)
        // 装饰缺失、格式错误或指向已移除的应用，都不影响原有列表和槽位。
        if let ids = try? values.decode(Set<String>.self, forKey: .separatorBefore) {
            separatorBefore = ids.intersection(applications.map(\.application.identifier))
        }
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
    private let readSystemPins: () -> [[String: Any]]?
    /// Notify menus after readback. Only a change to the effective strip invalidates a hover.
    /// true 需要重新核对安装和列表，false 只涉及名称、分隔线或未应用的新组。
    let changed = PassthroughSubject<Bool, Never>()
    @Published private var catalog = Catalog()
    @Published private(set) var issue: PinSetIssue?
    @Published private(set) var repairGeneration = 0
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

    init(defaults: UserDefaults, readSystemPins: @escaping () -> [[String: Any]]? = DockSettings.persistentApps) {
        self.defaults = defaults
        self.readSystemPins = readSystemPins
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

    private func nextName(_ base: String) -> String {
        var name = base, suffix = 1
        while groups.contains(where: { $0.name == name }) {
            suffix += 1
            name = "\(base) \(suffix)"
        }
        return name
    }

    func create() {
        guard canSwitch else { return }
        let group = PinSet(name: nextName(PinSetDefaults.newGroup))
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
        guard !group.contains(app) else { issue = .duplicate; return }
        edit(id) { $0.append(app) }
    }

    /// 两个原生对话框都会运行嵌套事件循环。候选只在本次调用中保留，不能让快捷键提前读到。
    func reselect(at index: Int, in group: PinSet, generation: Int, choose: () -> URL?,
                  confirm: (LaunchTarget) -> Bool) -> PinSetIssue? {
        guard generation == repairGeneration, group.applications.indices.contains(index) else { return .changed }
        let original = group.applications[index]
        let request = PresentationRequest(defaults: defaults)
        repairGeneration &+= 1
        let ticket = repairGeneration
        func current() -> Bool {
            request.isCurrent && ticket == repairGeneration && active == group
                && defaults.data(forKey: PinSetDefaults.key) == saved
                && missing.contains(original.application.identifier) && !original.isInstalledApp
        }
        guard current() else { return .changed }
        guard let url = choose() else { return nil }
        guard current() else { return .changed }
        guard let candidate = try? LaunchTarget(.application, url: url) else { return .application }
        guard candidate.application.identifier == original.application.identifier else { return .wrongIdentifier }
        var updated = group
        updated.applications[index] = candidate
        guard updated.valid else { return .duplicate }
        guard confirm(candidate) else { return nil }
        // 重新解析用户选中的 URL。即使路径和标识没变，应用包或可执行文件也可能已被替换。
        guard current(), (try? LaunchTarget(.application, url: url)) == candidate else { return .changed }
        edit(group.id) { $0[index] = candidate }
        return issue
    }

    /// A menu represents the displayed set (including its order), not the global editor selection.
    struct CopyPin: Equatable {
        let display: String
        let group: PinSet
        let item: DockItem
        let target: LaunchTarget
    }

    func copyPin(for item: DockItem, on display: String) -> CopyPin? {
        guard canSwitch, defaults.bool(forKey: CopyPinDefaults.enabled),
              item.kind == .app, item.pin == nil, item.id != TrashMenuConstants.finderID
        else { return nil }
        let profile = DisplayPreferences.load(for: display, defaults: defaults)
        guard profile.isEnabled, let group = effective(for: profile) else { return nil }
        if item.inRecentSection {
            guard !item.isRunning, profile.recentApps == .system,
                  defaults.bool(forKey: CopyPinDefaults.includeRecent) else { return nil }
        } else {
            guard item.runningOnly, item.isRunning, profile.runningItems != .hidden else { return nil }
        }
        let rules = PreviewPrivacyRules(defaults)
        let screens = PreviewPrivacyDisplay.connected(checkMirrors: rules.hideMirrors)
        let policy = PreviewPrivacyPolicy(rules: rules, displays: screens)
        guard policy.allowsPanel(on: display, bundleID: item.id),
              let app = try? LaunchTarget(.application, url: item.url), app.application.identifier == item.id,
              app.url.path == item.url.standardizedFileURL.path, !group.contains(app) else { return nil }
        return CopyPin(display: display, group: group, item: item, target: app)
    }

    func append(_ pin: CopyPin) {
        guard copyPin(for: pin.item, on: pin.display) == pin,
              let i = groups.firstIndex(where: { $0.id == pin.group.id }) else { return }
        var next = catalog
        next.groups[i].applications.append(pin.target)
        save(next)
    }

    struct CopyPinSwap: Equatable {
        let display: String
        let overrideID: UUID?
        let group: PinSet
        let item: DockItem
        let source: Int
        let wholeSet: Bool
        let privacy: PreviewPrivacyRules

        // 只限定目标。第 10 位以后的应用也可以和前 9 位交换。
        var targets: Range<Int> {
            let slots = group.applications.indices
            return wholeSet ? slots : slots.prefix(CopyPinSwapDefaults.firstSlots)
        }

        func isProtected(_ index: Int) -> Bool {
            privacy.excludedApps.contains(group.applications[index].application.identifier)
        }

        func canChoose(_ index: Int) -> Bool {
            targets.contains(index) && index != source && !isProtected(index)
                && group.applications[index].isInstalledApp
        }
    }

    // 读取副本可回退全局，写入不能：拒绝损坏的选择和已删除的指定组。
    private struct PinChoice: Decodable {
        let isEnabled: Bool
        let pinSetID: UUID?
    }

    private func editablePins(on display: String) -> (overrideID: UUID?, group: PinSet, privacy: PreviewPrivacyRules)? {
        guard canSwitch, defaults.data(forKey: PinSetDefaults.key) == saved else { return nil }
        let key = DisplayPreferenceConstants.keyPrefix + display
        var overrideID: UUID?
        if let raw = defaults.object(forKey: key) {
            guard let data = raw as? Data, let choice = try? PropertyListDecoder().decode(PinChoice.self, from: data),
                  choice.isEnabled else { return nil }
            overrideID = choice.pinSetID
        }
        guard let id = overrideID ?? catalog.selection, let group = groups.first(where: { $0.id == id }),
              group.applications.count > 1 else { return nil }
        let rules = PreviewPrivacyRules(defaults)
        let policy = PreviewPrivacyPolicy(rules: rules, displays: PreviewPrivacyDisplay.connected(checkMirrors: rules.hideMirrors))
        guard policy.allowsPanel(on: display) else { return nil }
        return (overrideID, group, rules)
    }

    func copyPinSwap(for item: DockItem, on display: String) -> CopyPinSwap? {
        guard defaults.bool(forKey: CopyPinSwapDefaults.enabled),
              item.kind == .app, !item.runningOnly, let pin = item.pin,
              pin.url == item.url, pin.application.identifier == item.id,
              let (overrideID, group, rules) = editablePins(on: display), !rules.excludedApps.contains(item.id),
              let source = group.applications.firstIndex(of: pin), pin.isInstalledApp else { return nil }
        return CopyPinSwap(display: display, overrideID: overrideID, group: group, item: item, source: source,
                           wholeSet: defaults.bool(forKey: CopyPinSwapDefaults.wholeSet), privacy: rules)
    }

    func swap(_ request: CopyPinSwap, with target: Int) -> Bool {
        guard copyPinSwap(for: request.item, on: request.display) == request,
              request.canChoose(target), let i = groups.firstIndex(where: { $0.id == request.group.id })
        else { return false }
        var next = catalog
        next.groups[i].applications.swapAt(request.source, target)
        save(next)
        return catalog == next
    }

    /// 两端保留完整副本下标。访达、已失效的安装和上一页都可能使它不同于数字键槽位。
    struct CopyPinOrder: Equatable {
        let display: String
        let overrideID: UUID?
        let group: PinSet
        let generation: Int
        let page: Range<Int>
        let visible: Range<Int>
        let firstSlot: Int
        let privacy: PreviewPrivacyRules

        func destination(from index: Int, before gap: Int) -> Int? {
            guard visible.contains(index), gap >= visible.lowerBound, gap <= visible.upperBound else { return nil }
            // 先拿走来源，再放到原空隙。来源两边的空隙都不改变顺序。
            let target = gap > index ? gap - 1 : gap
            return target == index ? nil : target
        }
    }

    func pinOrder(on display: String, page: ArraySlice<DockItem>) -> CopyPinOrder? {
        guard let first = page.firstIndex(where: { $0.pin != nil }),
              let last = page.lastIndex(where: { $0.pin != nil }), first < last, let pin = page[first].pin,
              let (overrideID, group, rules) = editablePins(on: display),
              let start = group.applications.firstIndex(of: pin) else { return nil }
        // 绘制时会省略失效项，不能把分属断点两端的图标当成相邻槽位。
        for (offset, item) in page[first...last].enumerated() {
            guard item.kind == .app, !item.runningOnly, !item.inRecentSection,
                  let app = item.pin, app.application.identifier == item.id, app.url == item.url,
                  group.applications.indices.contains(start + offset), group.applications[start + offset] == app,
                  !rules.excludedApps.contains(item.id), app.isInstalledApp else { return nil }
        }
        return CopyPinOrder(display: display, overrideID: overrideID, group: group, generation: repairGeneration,
                            page: page.indices, visible: first..<(last + 1), firstSlot: start, privacy: rules)
    }

    func insert(_ order: CopyPinOrder, from index: Int, before gap: Int, on display: String,
                page: ArraySlice<DockItem>) -> Bool {
        guard let target = order.destination(from: index, before: gap),
              pinOrder(on: display, page: page) == order,
              let i = groups.firstIndex(where: { $0.id == order.group.id }) else { return false }
        let offset = order.firstSlot - order.visible.lowerBound
        var next = catalog
        let app = next.groups[i].applications.remove(at: index + offset)
        next.groups[i].applications.insert(app, at: target + offset)
        save(next)
        return catalog == next
    }

    func remove(_ app: LaunchTarget, from id: UUID) {
        edit(id) { $0.removeAll { $0 == app } }
    }

    func toggleSeparator(before app: LaunchTarget, in group: PinSet) {
        guard canSwitch, selected == group, group.applications.contains(app), app.isInstalledApp,
              let index = groups.firstIndex(where: { $0.id == group.id }) else { return }
        var next = catalog
        next.groups[index].separatorBefore.formSymmetricDifference([app.application.identifier])
        save(next)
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
        next.groups[i].separatorBefore.formIntersection(next.groups[i].applications.map(\.application.identifier))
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
            // 回读接口本身也可能失败。仅在偏好仍是本次写入时撤销，不覆盖其他写入。
            if defaults.object(forKey: key) as? Data == data {
                defaults.set(saved, forKey: key)
                defaults.synchronize()
            }
            issue = .write
            return
        }
        // An override may change while global stays on another group (or system). Invalidate
        // the shared strip cache only after readback; a rename still leaves every strip intact.
        // 仅在末尾追加未选中的新组时，只刷新菜单，不替换现有副本。
        let stripChanged = enabled != next.enabled || catalog.selection != next.selection
            || groups.map(\.applications) != next.groups.prefix(groups.count).map(\.applications)
        saved = data
        // 即使切走后又选回同一组，之前的选择与确认也已过期。
        repairGeneration &+= 1
        catalog = next
        issue = nil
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

extension PinSetStore {
    /// 一次对话框只持有一份待确认的快照。更新预览本身永不写入。
    @MainActor
    final class SystemImport: ObservableObject, Identifiable {
        private let store: PinSetStore
        private let request: PresentationRequest
        private var closed = false
        private var saving = false
        @Published var name: String
        @Published private(set) var preview: SystemPinPreview?
        @Published private var failure: PinSetIssue?

        init(_ store: PinSetStore) {
            self.store = store
            request = PresentationRequest(defaults: store.defaults)
            name = store.nextName(PinSetDefaults.systemGroup)
            refresh()
        }

        private var current: Bool { !closed && request.isCurrent && store.canSwitch }
        var groupName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

        var issue: PinSetIssue? {
            guard let preview else { return failure }
            guard !preview.applications.isEmpty else { return .emptyPins }
            let proposed = groupName
            guard PinSet.validName(proposed), !store.groups.contains(where: { $0.name == proposed })
            else { return .invalidName }
            return failure
        }

        var canCreate: Bool {
            current && !saving && preview != nil && (issue == nil || issue == .write)
        }

        func cancel() {
            closed = true
            preview = nil
        }

        func refresh() {
            guard current, !saving else { return }
            preview = store.readSystemPins().map(SystemPinPreview.init)
            failure = preview == nil ? .systemRead : nil
        }

        func confirm() -> Bool {
            guard canCreate, let preview else { return false }
            // 偏好写入和通知都可能同步重入；保存期间拒绝第二次确认。
            saving = true
            defer { saving = false }
            let fresh = store.readSystemPins().map(SystemPinPreview.init)
            guard current, fresh == preview else {
                self.preview = nil
                failure = fresh == nil ? .systemRead : .systemChanged
                return false
            }
            var next = store.catalog
            next.groups.append(PinSet(name: groupName, applications: preview.applications))
            store.save(next)
            guard store.catalog == next else {
                failure = store.issue ?? .write
                return false
            }
            closed = true
            return true
        }
    }
}
