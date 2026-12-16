import AppKit
import UniformTypeIdentifiers

/// Deliver a URL to the exact application bundle under the pointer, never its default handler.
struct ProjectReceiver {
    var open: (URL, ApplicationTarget, @escaping (Error?) -> Void) -> Void = { url, app, completion in
        app.open([url], completion: completion)
    }
    var submitNewWindow: ApplicationTarget.Submit = ApplicationTarget.workspace
    var codeInstances: () -> [URL?] = {
        NSRunningApplication.runningApplications(withBundleIdentifier: VSCodeHistoryLayout.bundleID)
            .filter { !$0.isTerminated }.map(\.bundleURL)
    }
    var report: (String, String) -> Void = { title, detail in
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.runModal()
    }

    func openInNewWindow(_ folder: URL, with app: ApplicationTarget, completion: @escaping (Error?) -> Void) {
        app.open([], submit: { files, bundle, config, reply in
            // As in AppLaunch, a running app ignores launch arguments. Send them
            // via a fresh instance of this bundle, not an additional open-URL event.
            config.createsNewApplicationInstance = true
            config.arguments = [AppShortcutConstants.newWindow, folder.path]
            submitNewWindow(files, bundle, config, reply)
        }, completion: completion)
    }
}

extension IconsView {
    private struct ProjectAction {
        let project: ProjectTarget
        let collection: AppProjects
        let receiver: ProjectReceiver
        let fileID: NSObjectProtocol?

        var isCurrent: Bool {
            guard project.isAvailable, let fileID else { return false }
            return fileID.isEqual(project.currentFileID)
        }

        func choice(pinned: Bool, code: PinnedApplication?) -> ProjectQuickPickItem {
            var item = ProjectQuickPickItem(project, pinned: pinned) { IconsView.openProject(self) }
            if let code, code.identifier == VSCodeHistoryLayout.bundleID,
               project.isFolder, fileID != nil, AppLaunch.isLocalDirectory(project.url) {
                item.openInNewWindow = { IconsView.openProject(self, newWindow: code) }
            }
            return item
        }
    }

    func addRecentProjects(to menu: NSMenu, for item: DockItem, defaults: UserDefaults = .standard,
                           history: ProjectHistory = .current, receiver: ProjectReceiver = ProjectReceiver()) {
        guard !defaults.presentationProtected, let collection = AppProjects(app: item, defaults: defaults) else { return }
        let pins = collection.pinned
        let recent = collection.recent(excluding: pins, history: history)
        let titles = ProjectTarget.menuTitles(for: pins + recent)

        func selection(_ project: ProjectTarget) -> ProjectAction {
            ProjectAction(project: project, collection: collection, receiver: receiver, fileID: project.currentFileID)
        }
        func row(_ selection: ProjectAction, action: Selector) -> NSMenuItem {
            let project = selection.project
            let title = titles[project.url] ?? project.url.lastPathComponent
            let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
            entry.target = self
            entry.toolTip = project.url.path
            entry.representedObject = selection
            return entry
        }

        let visiblePins = pins.filter(\.isAvailable).map(selection)
        let recentActions = recent.map(selection)
        if defaults.bool(forKey: ProjectQuickPickDefaults.enabled) {
            let code = collection.offersNewWindow ? PinnedApplication(selection: collection.application.url) : nil
            let choices = visiblePins.map { $0.choice(pinned: true, code: code) }
                + recentActions.map { $0.choice(pinned: false, code: code) }
            let entry = menu.addItem(withTitle: ProjectQuickPickDefaults.menuTitle,
                                     action: #selector(findProject(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = ProjectQuickPickSnapshot(collection, items: choices)
            menu.addItem(.separator())
        }
        for project in visiblePins {
            let entry = row(project, action: #selector(menuOpenProject(_:)))
            entry.image = NSImage(systemSymbolName: "pin.fill", accessibilityDescription: "已固定")
            menu.addItem(entry)
        }
        if !visiblePins.isEmpty { menu.addItem(.separator()) }
        for project in recentActions { menu.addItem(row(project, action: #selector(menuOpenProject(_:)))) }
        if !recent.isEmpty { menu.addItem(.separator()) }

        guard collection.canPin else { return }
        let choose = NSMenuItem(title: collection.isFinder ? "固定文件夹…" : "固定项目…",
                                action: #selector(choosePinnedProject(_:)), keyEquivalent: "")
        choose.target = self
        choose.representedObject = collection
        menu.addItem(choose)
        if !recent.isEmpty {
            let pin = NSMenu()
            for project in recentActions { pin.addItem(row(project, action: #selector(pinProject(_:)))) }
            menu.addItem(withTitle: "从最近使用中固定", action: nil, keyEquivalent: "").submenu = pin
        }
        if !pins.isEmpty {
            let unpin = NSMenu()
            for project in pins { unpin.addItem(row(selection(project), action: #selector(unpinProject(_:)))) }
            menu.addItem(withTitle: "取消固定", action: nil, keyEquivalent: "").submenu = unpin
        }
        menu.addItem(.separator())
    }

    @objc private func findProject(_ sender: NSMenuItem) {
        guard let snapshot = sender.representedObject as? ProjectQuickPickSnapshot,
              let screen = window?.screen else { return }
        ProjectQuickPickPanel.show(snapshot, on: screen)
    }

    @objc private func choosePinnedProject(_ sender: NSMenuItem) {
        guard let collection = sender.representedObject as? AppProjects,
              !collection.defaults.presentationProtected else { return }
        let request = PresentationRequest(defaults: collection.defaults)
        let panel = NSOpenPanel()
        panel.prompt = "固定"
        panel.canChooseDirectories = !collection.isXcode
        panel.canChooseFiles = !collection.isFinder
        panel.allowsMultipleSelection = true
        if collection.isXcode {
            panel.message = "选择 Xcode 项目、工作区或 Package.swift。"
            panel.allowedContentTypes = (ProjectMenuPreference.xcodeExtensions + ["swift"]).compactMap { UTType(filenameExtension: $0) }
        } else if !collection.isFinder {
            panel.message = "选择项目文件夹或已保存的工作区。"
            if let workspace = UTType(filenameExtension: ProjectMenuPreference.workspaceExtension) {
                panel.allowedContentTypes = [.folder, workspace]
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { response in
            guard request.isCurrent, response == .OK else { return }
            let skipped = panel.urls.filter { !collection.pin($0) }
            if !skipped.isEmpty {
                ProjectReceiver().report("未能固定以下项目", skipped.map(\.path).joined(separator: "\n"))
            }
        }
    }

    @objc private func pinProject(_ sender: NSMenuItem) {
        guard let action = sender.representedObject as? ProjectAction,
              !action.collection.defaults.presentationProtected else { return }
        if !action.isCurrent || !action.collection.pin(action.project.url) {
            action.receiver.report("项目已不可用", action.project.url.path)
        }
    }

    @objc private func unpinProject(_ sender: NSMenuItem) {
        guard let action = sender.representedObject as? ProjectAction,
              !action.collection.defaults.presentationProtected else { return }
        action.collection.unpin(action.project)
    }

    @objc private func menuOpenProject(_ sender: NSMenuItem) {
        guard let action = sender.representedObject as? ProjectAction else { return }
        Self.openProject(action)
    }

    private static func openProject(_ action: ProjectAction, newWindow: PinnedApplication? = nil) {
        guard !action.collection.defaults.presentationProtected else { return }
        if newWindow != nil {
            guard action.collection.offersNewWindow,
                  action.collection.defaults.bool(forKey: ProjectQuickPickDefaults.enabled) else { return }
        }
        guard action.isCurrent, newWindow == nil || AppLaunch.isLocalDirectory(action.project.url) else {
            action.receiver.report("项目已不可用", action.project.url.path)
            return
        }
        let app = action.collection.app
        guard action.collection.applicationAvailable, newWindow?.isAvailable != false else {
            action.receiver.report("应用已不可用", app.url.path)
            return
        }
        let request = PresentationRequest(defaults: action.collection.defaults)
        let completion: (Error?) -> Void = { error in
            if let error { DispatchQueue.main.async {
                guard request.isCurrent else { return }
                action.receiver.report("未能用 \(app.name) 打开项目", error.localizedDescription)
            } }
        }
        let target = action.collection.application
        guard let newWindow else {
            action.receiver.open(action.project.url, target, completion)
            return
        }
        // Even with Launch Services substitution disabled, VS Code can forward
        // arguments to a running peer using the same user data directory.
        guard action.receiver.codeInstances().allSatisfy({
            $0?.resolvingSymlinksInPath().path == newWindow.path
        }) else {
            action.receiver.report(ProjectQuickPickDefaults.ambiguousInstallation,
                                   ProjectQuickPickDefaults.ambiguousInstallationHelp)
            return
        }
        action.receiver.openInNewWindow(action.project.url, with: target, completion: completion)
    }
}
