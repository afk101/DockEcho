import AppKit

/// A menu row represents one process, not a bundle ID, ordinal or window sample.
struct RunningAppCommand {
    let name: String
    let pid: pid_t
    var icon: NSImage?
    let open: () -> Void

    static func current() -> [Self] {
        DockModel.regularApplications().filter { !$0.isTerminated }.map { app in
            let name = app.localizedName ?? app.bundleURL?.deletingPathExtension().lastPathComponent
                ?? app.bundleIdentifier ?? "应用 \(app.processIdentifier)"
            let icon = app.icon?.copy() as? NSImage
            icon?.size = DisplayPreferenceConstants.runningMenuIcon
            return Self(name: name, pid: app.processIdentifier, icon: icon) { reopen(app) }
        }
    }

    private static func reopen(_ app: NSRunningApplication) {
        guard !app.isTerminated, app.activationPolicy == .regular else { return }
        app.unhide()
        // Like a Dock click, ask Launch Services to reopen even if no window is visible.
        // If a URL would be ambiguous, address only this process; never choose a peer.
        guard let url = app.bundleURL, let id = app.bundleIdentifier,
              let target = ApplicationTarget(DockItem(id: id, url: url, name: "", isRunning: true, kind: .app)),
              NSRunningApplication.runningApplications(withBundleIdentifier: id).filter({
                  $0.bundleURL?.standardizedFileURL == url.standardizedFileURL
              }) == [app] else {
            app.activate(options: [.activateAllWindows])
            return
        }
        guard !app.isTerminated else { return }
        target.open([]) { error in
            if error == nil, !app.isTerminated { app.activate(options: [.activateAllWindows]) }
        }
    }
}
