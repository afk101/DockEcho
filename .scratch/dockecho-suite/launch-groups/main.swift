import AppKit

let fm = FileManager.default
let root = URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true).resolvingSymlinksInPath()
let receiver = root.deletingLastPathComponent().appendingPathComponent("Receiver")
let suite = "DockEcho.LaunchProbe." + root.lastPathComponent
let defaults = UserDefaults(suiteName: suite)!
let editor = root.appendingPathComponent("工作/编辑器.app", isDirectory: true)
let other = root.appendingPathComponent("个人/编辑器.app", isDirectory: true)
let calendar = root.appendingPathComponent("日历.app", isDirectory: true)
let proxy = root.appendingPathComponent("目录接收器.app", isDirectory: true)
let finder = TrashMenuConstants.finderURL
let workspace = root.appendingPathComponent("书展.code-workspace")
let folder = root.appendingPathComponent("海报", isDirectory: true)
let file = root.appendingPathComponent("提纲.txt")
let moved = root.appendingPathComponent("暂存.txt")
let projectText = #"{"folders":[{"path":"海报"}]}"#
let packages = [editor: "org.dockecho.sample.editor", other: "org.dockecho.sample.editor",
                calendar: "org.dockecho.sample.calendar", proxy: "org.dockecho.sample.directory"]

func installSample(at url: URL, id: String) throws {
    let contents = url.appendingPathComponent("Contents")
    let bin = contents.appendingPathComponent("MacOS")
    try fm.createDirectory(at: bin, withIntermediateDirectories: true)
    let info = ["CFBundleIdentifier": id, "CFBundleExecutable": "Receiver", "CFBundlePackageType": "APPL"]
    try PropertyListEncoder().encode(info).write(to: contents.appendingPathComponent("Info.plist"))
    try fm.copyItem(at: receiver, to: bin.appendingPathComponent("Receiver"))
}

@MainActor func save() throws {
    for (url, id) in packages { try installSample(at: url, id: id) }
    try fm.createDirectory(at: folder, withIntermediateDirectories: false)
    try Data(projectText.utf8).write(to: workspace)
    try Data("海报样本".utf8).write(to: folder.appendingPathComponent("marker.txt"))
    try Data("原始提纲".utf8).write(to: file)
    let store = LaunchGroupStore(defaults: defaults) { _, _, _, _ in fatalError("unexpected delivery") }
    precondition(!store.enabled && store.groups.isEmpty)
    defaults.set(true, forKey: LaunchGroupDefaults.enabledKey)
    store.create()
    let id = store.selected!.id
    precondition(store.rename(id, to: "书展布置"))
    try store.add(LaunchTarget(.project, url: workspace, openWith: editor), to: id)
    try store.add(LaunchTarget(.folder, url: folder), to: id)
    try store.add(LaunchTarget(.file, url: file, openWith: editor), to: id)
    try store.add(LaunchTarget(.application, url: calendar), to: id)
    try store.add(LaunchTarget(.application, url: other), to: id)
    store.setChecked(false, for: store.selected!.entries.last!.id)
    store.create()
    precondition(store.rename(store.selected!.id, to: "另一组"))
    precondition(defaults.synchronize())
    print("save pid=\(getpid()) groups=2 rows=5 checked=4 selected=另一组")
}

final class Deliveries {
    var received = [[String]]()

    func submit(_ urls: [URL], app: URL, config: NSWorkspace.OpenConfiguration,
                reply: @escaping (URL?, String?, Error?) -> Void) {
        precondition(!config.allowsRunningApplicationSubstitution && !config.promptsUserIfNeeded)
        precondition(config.arguments.isEmpty && config.appleEvent == nil)
        let bundle = app == finder ? proxy : app
        let binary = bundle.appendingPathComponent("Contents/MacOS/Receiver")
        precondition(packages[bundle] != nil && binary.resolvingSymlinksInPath().path.hasPrefix(root.path + "/"))
        precondition(fm.contentsEqual(atPath: receiver.path, andPath: binary.path))
        precondition(urls.allSatisfy { [workspace, folder, file].contains($0) })
        let task = Process(), input = Pipe(), output = Pipe()
        task.executableURL = binary
        task.standardInput = input
        task.standardOutput = output
        try! task.run()
        input.fileHandleForWriting.write(try! JSONEncoder().encode([app.path] + urls.map(\.path)))
        input.fileHandleForWriting.closeFile()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        precondition(task.terminationStatus == 0)
        let result = try! JSONDecoder().decode([String].self, from: data)
        precondition(result[0] == String(task.processIdentifier) && result[1] == bundle.path && result[2] == packages[bundle])
        precondition(result[3] == app.path && result[4] == (app == finder ? "com.apple.finder" : packages[app]))
        precondition(result[5] == (urls.first?.path ?? ""))
        let path = app.path.replacingOccurrences(of: root.path + "/", with: "")
        print("received pid=\(result[0]) id=\(result[4]) app=\(path) proxy=\(app == finder) resource=\(urls.first?.lastPathComponent ?? "-") marker=\(result[6])")
        received.append(result)
        reply(URL(fileURLWithPath: result[3]), result[4], nil)
    }
}

@MainActor func views(in root: NSView) -> [NSView] { [root] + root.subviews.flatMap { views(in: $0) } }

@MainActor func reopen() throws {
    defer { defaults.removePersistentDomain(forName: suite) }
    let deliveries = Deliveries()
    let store = LaunchGroupStore(defaults: defaults, submit: deliveries.submit)
    let group = store.groups.first!
    precondition(store.enabled && store.groups.count == 2 && store.selected?.name == "另一组")
    precondition(group.name == "书展布置" && group.entries.map(\.checked) == [true, true, true, true, false])
    precondition(group.entries.map(\.target.url) == [workspace, folder, file, calendar, other])
    let privacy = PreviewPrivacy(defaults: defaults)
    let dock = DockController(realDock: RealDockWatcher(), defaults: defaults, privacy: privacy) { _ in fatalError() }
    var panel: NSPanel!
    dock.panels.launchGroups = store
    dock.panels.launchPanel = LaunchGroupPanel(store: store) { panel = $0 }
    let login = LoginItemSettings(service: LoginItemService(status: { .disabled }, setEnabled: { _ in fatalError() },
                                                            openSettings: { fatalError() }))
    let settings = DockEchoSettings(controller: dock, previews: PreviewPreferences(defaults: defaults), privacy: privacy,
        folders: FolderPreviewPreferences(defaults: defaults), system: SystemSettingsGroups(login: login,
            updates: ReleaseSettings(), shortcuts: DockEchoShortcuts(defaults: defaults)), setMoveEnabled: { _ in fatalError() })
    let host = AppDelegate(settings: settings, notifications: NotificationCenter(), permissionState: { (false, false) })
    defer { host.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
    func settle() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        panel.contentView!.layoutSubtreeIfNeeded()
        precondition(!panel.isVisible)
    }
    func enter(_ menu: NSMenu) {
        let item = menu.item(withTitle: LaunchGroupDefaults.menuTitle)!
        precondition(!item.isHidden && NSApp.sendAction(item.action!, to: item.target, from: item))
        settle()
    }
    func pick(_ name: String) {
        let popup = views(in: panel.contentView!).compactMap { $0 as? NSPopUpButton }.first!
        popup.menu!.performActionForItem(at: popup.indexOfItem(withTitle: name))
        settle()
        precondition(store.selected?.name == name)
    }
    func click(_ title: String) {
        let button = views(in: panel.contentView!).compactMap { $0 as? NSButton }.first { $0.title == title }!
        precondition(button.isEnabled)
        button.performClick(nil)
        settle()
    }
    enter(host.startCommands())
    pick(group.name)
    let original = panel
    let copy = DockWindow(panels: dock.panels)
    let item = DockItem(id: TrashMenuConstants.finderID, url: finder, name: "访达", isRunning: true, kind: .app)
    copy.update(items: [item], settings: DockSettings(), on: NSScreen.screens.first!, centerTiles: true)
    let rootView = copy.contentView as! DockRootView
    rootView.layoutSubtreeIfNeeded()
    let icons = rootView.icons
    let point = icons.convert(NSPoint(x: icons.bounds.midX, y: icons.metrics.base / 2), to: nil)
    let event = NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [], timestamp: 0,
        windowNumber: copy.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 0)!
    enter(icons.menu(for: event)!)
    precondition(original === panel && !copy.isVisible)
    pick("另一组")
    pick(group.name)
    precondition(deliveries.received.isEmpty)
    print("reopen pid=\(getpid()) group=书展布置 menu+copy presentations=2 receipts=0")
    click("打开这组")
    let all = [projectText, "海报样本", "原始提纲", "app-only"]
    precondition(deliveries.received.map { $0[6] } == all)
    precondition(group.entries.prefix(4).allSatisfy { store.status[$0.id] == .confirmed })
    RunLoop.main.run(until: Date().addingTimeInterval(NSEvent.doubleClickInterval))
    try fm.moveItem(at: file, to: moved)
    click("打开这组")
    precondition(deliveries.received.map { $0[6] } == all + [all[0], all[1], all[3]])
    precondition(store.candidates(.retry).map(\.target.url) == [file])
    precondition(store.status[group.entries[2].id] == .failed(.resource))
    try fm.moveItem(at: moved, to: file)
    click("只重试失败项")
    precondition(deliveries.received.map { $0[6] } == all + [all[0], all[1], all[3], all[2]])
    precondition(deliveries.received.map { $0[3] } == [editor, finder, editor, calendar, editor, finder, calendar, editor].map(\.path))
    precondition(store.candidates(.retry).isEmpty && store.status[group.entries[4].id] == nil)
    defaults.set(false, forKey: LaunchGroupDefaults.enabledKey)
    precondition(panel.contentView == nil && icons.menu(for: event)!.item(withTitle: LaunchGroupDefaults.menuTitle) == nil)
    print("PASS first=4 missing=3 failure=提纲.txt retry=1 unchecked=0 wrong-copy=0 disabled=closed")
}

setbuf(stdout, nil)
try MainActor.assumeIsolated {
    precondition(root.lastPathComponent.hasPrefix("sample-") && NSApplication.shared.activationPolicy() == .prohibited)
    if CommandLine.arguments.last == "save" { try save() } else { try reopen() }
}
