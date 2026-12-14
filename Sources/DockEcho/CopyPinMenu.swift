import AppKit
import Combine

/// One action per disposable menu. The row retains its target, never the Dock window.
@MainActor
final class CopyPinMenu: NSObject {
    private weak var row: NSMenuItem?
    private weak var menu: NSMenu?
    private weak var source: DockWindow?
    private let index: Int
    private let pin: PinSetStore.CopyPin
    private let process: NSRunningApplication?
    private var observers = Set<AnyCancellable>()

    private static func runningInstallation(_ item: DockItem) -> NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: item.id)
            .first { $0.activationPolicy == .regular && MouseWindow.matches($0, item) }
    }

    init?(in menu: NSMenu, at index: Int, icons: IconsView) {
        guard icons.defaults.bool(forKey: CopyPinDefaults.enabled), icons.items.indices.contains(index),
              let dock = icons.window as? DockWindow, dock.displayID != 0,
              let screen = ScreenGeometry.screen(withID: dock.displayID) else { return nil }
        let store = icons.panels.pinSets
        guard let pin = store.copyPin(for: icons.items[index], on: ScreenGeometry.displayKey(screen)) else { return nil }
        process = Self.runningInstallation(pin.item)
        guard pin.item.isRunning == (process != nil) else { return nil }
        if !pin.item.isRunning {
            // In a custom strip only the recents after the first divider are unpinned, closed apps.
            let settings = icons.metrics.settings
            guard settings.showRecents, !settings.staticOnly,
                  icons.items[..<index].contains(where: { $0.kind == .separator }) else { return nil }
        }
        self.pin = pin
        self.index = index
        self.menu = menu
        source = dock
        super.init()
        let name = pin.group.name
        let limit = CopyPinDefaults.nameEdge
        let label = name.count <= 2 * limit ? name : "\(name.prefix(limit))…\(name.suffix(limit))"
        let row = menu.addItem(withTitle: "固定到「\(label)」（共用此组的屏幕同步）",
                               action: #selector(choose(_:)), keyEquivalent: "")
        if label != name { row.toolTip = name }
        row.target = self
        row.representedObject = self
        self.row = row

        // Retire even if a change is immediately reversed before AppKit delivers the action.
        let center = NotificationCenter.default
        center.publisher(for: NSWindow.willCloseNotification, object: dock)
            .merge(with: center.publisher(for: NSApplication.didChangeScreenParametersNotification))
            .sink { [weak self] _ in self?.retire() }.store(in: &observers)
        store.changed.sink { [weak self] _ in self?.retire() }.store(in: &observers)
        center.publisher(for: UserDefaults.didChangeNotification, object: store.defaults)
            .sink { [weak self] _ in
                guard let self, store.copyPin(for: pin.item, on: pin.display) != pin else { return }
                self.retire()
            }.store(in: &observers)
    }

    func retire() {
        observers.removeAll()
        row?.isHidden = true
        row?.title = ""
        row?.toolTip = nil
        row?.target = nil
        row?.action = nil
        row?.representedObject = nil
        row = nil
    }

    @objc private func choose(_ sender: NSMenuItem) {
        guard sender === row, let menu, sender.menu === menu, sender.representedObject as? CopyPinMenu === self,
              let source, let screen = ScreenGeometry.screen(withID: source.displayID),
              ScreenGeometry.displayKey(screen) == pin.display,
              let icons = (source.contentView as? DockRootView)?.icons, icons.window === source,
              icons.items.indices.contains(index), icons.items[index] == pin.item else { return }
        if let process {
            guard process.activationPolicy == .regular, MouseWindow.matches(process, pin.item) else { return }
        } else if Self.runningInstallation(pin.item) != nil { return }
        let request = pin
        retire()
        icons.panels.pinSets.append(request)
    }
}
