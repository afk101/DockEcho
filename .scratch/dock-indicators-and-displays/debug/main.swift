import AppKit
import ApplicationServices

func displayProbe() {
    let watcher = RealDockWatcher()
    watcher.start(trackingBounds: false)
    guard let dock = watcher.visibleDock,
          let screen = ScreenGeometry.screen(withID: dock.displayID),
          let echo = NSWorkspace.shared.runningApplications.first(where: {
              $0.executableURL?.path == "/Applications/DockEcho.app/Contents/MacOS/DockEcho"
          }) else {
        print("INCONCLUSIVE: native Dock or installed DockEcho unavailable")
        exit(2)
    }
    let settings = DockSettings.load()
    let display = CGDisplayBounds(dock.displayID)
    let actual = DockCoverRegion(dock: dock, display: display, settings: settings, scale: screen.backingScaleFactor)
    let atOne = DockCoverRegion(dock: dock, display: display, settings: settings, scale: 1)
    print("nativeDock display=\(dock.displayID) scale=\(screen.backingScaleFactor) frame=\(dock.frame)")
    print("region actual=\(actual != nil) atOne=\(atOne != nil)")
    print("installedPid=\(echo.processIdentifier)")
    let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
    let levels = Int(CGWindowLevelForKey(.dockWindow))
    var echoOnNativeScreen = 0
    for info in windows {
        let level = info[kCGWindowLayer as String] as? Int ?? 0
        let pid = info[kCGWindowOwnerPID as String] as? Int32
        guard level >= levels, let pid, [echo.processIdentifier, dock.pid].contains(pid),
              let dict = info[kCGWindowBounds as String] as? NSDictionary,
              let bounds = CGRect(dictionaryRepresentation: dict),
              let disp = NSScreen.screens.first(where: { CGDisplayBounds(ScreenGeometry.displayID($0)).contains(bounds) }) else { continue }
        let id = ScreenGeometry.displayID(disp)
        if pid == echo.processIdentifier, id == dock.displayID { echoOnNativeScreen += 1 }
        print("owner=\(pid == dock.pid ? "native" : "DockEcho") id=\(info[kCGWindowNumber as String] ?? "?") level=\(level) display=\(id) frame=\(bounds)")
    }
    if echoOnNativeScreen == 0 && actual == nil && atOne != nil {
        print("RED: native Dock display lacks a DockEcho window. Changing only the scale input makes the region eligible.")
        exit(1)
    }
    guard echoOnNativeScreen > 0 else {
        print("INCONCLUSIVE: no DockEcho window on the native display, for another reason")
        exit(2)
    }
}

// Read the controller's rendered dot layer without adding a test hook to the app.
func member<Value>(_ name: String, of object: Any) -> Value? {
    Mirror(reflecting: object).children.first(where: { $0.label == name })?.value as? Value
}

@MainActor
func exitProbe(_ fixtureURL: URL, demote: Bool, eventsOnly: Bool) {
    let id = "org.local.dockecho.exitprobe"
    let workspace = NSWorkspace.shared
    var exitTime: Date?
    var fixturePID: pid_t?
    let dock = DockController(realDock: RealDockWatcher())
    dock.start()
    if eventsOnly {
        guard let timer: Timer = member("prefsTimer", of: dock) else {
            print("INCONCLUSIVE: cannot isolate application events")
            exit(2)
        }
        timer.invalidate()
        DistributedNotificationCenter.default().removeObserver(
            dock, name: NSNotification.Name("com.apple.dock.prefchanged"), object: nil
        )
    }

    func dots() -> [Bool] {
        let windows: [CGDirectDisplayID: DockWindow] = member("windows", of: dock) ?? [:]
        return windows.values.compactMap {
            guard let root = $0.contentView as? DockRootView,
                  let items: [DockItem] = member("items", of: root.icons),
                  let layers: [CALayer?] = member("dotLayers", of: root.icons),
                  let index = items.firstIndex(where: { $0.id == id }) else { return nil }
            return layers[index]?.isHidden == false
        }
    }

    func record(_ label: String) {
        let handle = workspace.runningApplications.first { $0.bundleIdentifier == id }
        let live = fixturePID.map { kill($0, 0) == 0 } ?? false
        print("\(label) osProcess=\(live) appKitListed=\(handle != nil) appKitTerminated=\(handle?.isTerminated.description ?? "-") role=\(handle.map { String($0.activationPolicy.rawValue) } ?? "-") dots=\(dots())")
    }

    func checkRoleEvents(_ application: NSRunningApplication) async {
        let pid = application.processIdentifier
        for (signal, policy) in [(SIGUSR1, NSApplication.ActivationPolicy.accessory), (SIGUSR2, .regular)] {
            guard kill(pid, signal) == 0 else { exit(2) }
            try? await Task.sleep(nanoseconds: 250_000_000)
            record("after changing activation policy to \(policy.rawValue)")
            guard kill(pid, 0) == 0, application.activationPolicy == policy else {
                print("INCONCLUSIVE: live fixture did not change activation policy")
                exit(2)
            }
            guard dots().contains(true) == (policy == .regular) else {
                print("RED: indicator did not follow the role change without polling")
                exit(1)
            }
        }
        guard application.terminate() else { exit(2) }
        try? await Task.sleep(nanoseconds: 250_000_000)
        record("after terminating the fixture")
        guard kill(pid, 0) != 0 else { exit(2) }
        let stale = dots().contains(true)
        print(stale ? "RED: indicator survived termination" : "Launch, both role changes, and exit updated the indicator without polling")
        exit(stale ? 1 : 0)
    }

    let nc = workspace.notificationCenter
    _ = nc.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: nil) { note in
        MainActor.assumeIsolated {
            guard let application = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  application.bundleIdentifier == id else { return }
            exitTime = Date()
            record("exit notification")
        }
    }
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.activates = false
    workspace.openApplication(at: fixtureURL, configuration: configuration) { application, error in
        DispatchQueue.main.async {
            guard let application, error == nil else { print("INCONCLUSIVE: fixture launch failed"); exit(2) }
            fixturePID = application.processIdentifier
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                record(demote ? "before backgrounding" : "before exit")
                guard dots().contains(true) else {
                    print("INCONCLUSIVE: no initial running dot")
                    exit(2)
                }
                if eventsOnly {
                    Task { await checkRoleEvents(application) }
                    return
                }
                let requested = demote ? kill(application.processIdentifier, SIGUSR1) == 0 : application.terminate()
                guard requested else {
                    print("INCONCLUSIVE: fixture did not accept the state change")
                    exit(2)
                }
                for interval in [0.05, 0.25, 1.2] {
                    DispatchQueue.main.asyncAfter(deadline: .now() + interval) {
                        record("+\(interval)s")
                    }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                    if demote {
                        guard let fixturePID, kill(fixturePID, 0) == 0,
                              application.activationPolicy != .regular, exitTime == nil else {
                            print("INCONCLUSIVE: role change did not complete while alive")
                            exit(2)
                        }
                        let stale = dots().contains(true)
                        print(stale ? "RED: visible running dot survives a switch to background" : "Observed the test dot clear after role change")
                        exit(stale ? 1 : 0)
                    }
                    guard let fixturePID, kill(fixturePID, 0) != 0, exitTime != nil else {
                        print("INCONCLUSIVE: fixture did not exit")
                        exit(2)
                    }
                    let stale = dots().contains(true)
                    print(stale ? "RED: visible running dot survives process termination" : "Observed the test dot clear after termination")
                    exit(stale ? 1 : 0)
                }
            }
        }
    }
}

let mode = CommandLine.arguments.dropFirst().first
if mode == "display" { displayProbe() }
else if mode == "exit" || mode == "demote" || mode == "events", let path = CommandLine.arguments.dropFirst(2).first {
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    MainActor.assumeIsolated { exitProbe(URL(fileURLWithPath: path), demote: mode == "demote", eventsOnly: mode == "events") }
    app.run()
} else {
    print("Usage: probe display | {exit|demote|events} /path/to/fixture.app")
    exit(2)
}
