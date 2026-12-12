import AppKit
import Combine

/// A single choice across the status menu and every Finder context menu. No launch commands.
@MainActor
final class PinSetMenu: NSObject {
    private enum Choice { case system, group(UUID) }

    private let store: PinSetStore
    private let roots = NSHashTable<NSMenuItem>.weakObjects()
    private weak var status: NSMenuItem?
    private var observers = Set<AnyCancellable>()

    init(store: PinSetStore) {
        self.store = store
        super.init()
        store.changed.sink { [weak self] _ in self?.refresh() }.store(in: &observers)
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification, object: store.defaults)
            .map { _ in store.defaults.presentationProtected }
            .prepend(store.defaults.presentationProtected)
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in self?.refresh() }.store(in: &observers)
    }

    func add(to menu: NSMenu, persistent: Bool = false) {
        guard persistent || store.canSwitch else { return }
        let root = NSMenuItem(title: PinSetDefaults.title, action: nil, keyEquivalent: "")
        if persistent { status = root }
        menu.addItem(root)
        roots.add(root)
        rebuild(root)
    }

    func retireStatusItem() {
        guard let status else { return }
        roots.remove(status)
        status.submenu?.discardPrivateItems()
        status.submenu = nil
        self.status = nil
    }

    private func refresh() {
        for root in roots.allObjects where root.menu != nil { rebuild(root) }
    }

    private func rebuild(_ root: NSMenuItem) {
        root.submenu?.discardPrivateItems()
        root.submenu = nil
        root.isHidden = !store.canSwitch
        guard store.canSwitch else { return }
        let menu = NSMenu(title: PinSetDefaults.title)
        menu.autoenablesItems = false
        func add(_ title: String, _ choice: Choice, checked: Bool) {
            let row = menu.addItem(withTitle: title, action: #selector(choose(_:)), keyEquivalent: "")
            row.representedObject = choice
            row.target = self
            row.state = checked ? .on : .off
        }
        add(PinSetDefaults.system, .system, checked: store.selected == nil)
        if !store.groups.isEmpty { menu.addItem(.separator()) }
        for group in store.groups {
            add(group.name, .group(group.id), checked: store.selected?.id == group.id)
        }
        if store.issue == .write {
            menu.addItem(withTitle: PinSetIssue.write.rawValue, action: nil, keyEquivalent: "").isEnabled = false
        }
        // A rebuilt submenu can outlive a disposable Finder menu under AppKit tracking.
        menu.retireOnPresentation(store.defaults)
        root.submenu = menu
    }

    @objc private func choose(_ sender: NSMenuItem) {
        guard store.canSwitch, let menu = sender.menu, roots.allObjects.contains(where: { $0.submenu === menu }),
              let choice = sender.representedObject as? Choice else { return }
        switch choice {
        case .system: store.select(nil)
        case .group(let id): store.select(id)
        }
        if store.issue == .write { refresh() }
    }
}
