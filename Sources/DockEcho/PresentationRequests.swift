import AppKit
import Combine

/// A response belongs only to the uninterrupted, unprotected interval in which it was requested.
/// Check on the main queue, before reading a selection or showing a possibly path-bearing error.
final class PresentationRequest {
    private let defaults: UserDefaults
    private var lifetime: AnyCancellable?
    var isCurrent: Bool { lifetime != nil && !defaults.presentationProtected }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        guard !defaults.presentationProtected else { return }
        lifetime = NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification, object: defaults)
            .sink { [weak self] _ in
                if defaults.presentationProtected { self?.lifetime = nil }
            }
    }

    func report(_ error: Error?) {
        guard let error else { return }
        DispatchQueue.main.async { [self] in
            if isCurrent { NSApp.presentError(error) }
        }
    }
}

extension NSMenu {
    /// Only for disposable DockEcho menus, never the status menu or an AppKit-owned picker.
    /// Observe each level: AppKit can keep a submenu alive after releasing its parent.
    func retireOnPresentation(_ defaults: UserDefaults) {
        guard !defaults.presentationProtected else { return }
        NotificationCenter.default.addObserver(self, selector: #selector(dockEchoCheckPrivacy(_:)),
                                               name: UserDefaults.didChangeNotification, object: defaults)
        for item in items { item.submenu?.retireOnPresentation(defaults) }
    }

    @objc private func dockEchoCheckPrivacy(_ note: Notification) {
        if (note.object as? UserDefaults)?.presentationProtected == true { discardPrivateItems() }
    }

    func discardPrivateItems() {
        guard !items.isEmpty else { return }
        cancelTrackingWithoutAnimation()
        for item in items where !item.isSeparatorItem {
            item.submenu?.discardPrivateItems()
            item.target = nil
            item.action = nil
            item.representedObject = nil
            item.toolTip = nil
            item.title = ""
            item.isEnabled = false
        }
        removeAllItems()
    }
}

extension NSWindow {
    func dismissPrivateSheets() {
        for sheet in sheets {
            sheet.orderOut(nil)
            if let picker = sheet as? NSOpenPanel { picker.cancel(nil) }
            else { endSheet(sheet, returnCode: .cancel) }
        }
    }
}
