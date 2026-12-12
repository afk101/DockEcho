import AppKit
import UniformTypeIdentifiers

extension IconsView {
    private struct ProjectAction {
        let project: ProjectTarget
        let collection: AppProjects
    }

    func addRecentProjects(to menu: NSMenu, for item: DockItem, defaults: UserDefaults = .standard,
                           history: ProjectHistory = .current) {
        guard let collection = AppProjects(app: item, defaults: defaults) else { return }
        let pins = collection.pinned
        let recent = collection.recent(excluding: pins, history: history)
        let all = pins + recent

        func row(_ project: ProjectTarget, action: Selector) -> NSMenuItem {
            let entry = NSMenuItem(title: project.menuTitle(among: all), action: action, keyEquivalent: "")
            entry.target = self
            entry.toolTip = project.url.path
            entry.representedObject = ProjectAction(project: project, collection: collection)
            return entry
        }

        let visiblePins = pins.filter(\.isAvailable)
        for project in visiblePins {
            let entry = row(project, action: #selector(menuOpenProject(_:)))
            entry.image = NSImage(systemSymbolName: "pin.fill", accessibilityDescription: "已固定")
            menu.addItem(entry)
        }
        if !visiblePins.isEmpty { menu.addItem(.separator()) }
        for project in recent { menu.addItem(row(project, action: #selector(menuOpenProject(_:)))) }
        if !recent.isEmpty { menu.addItem(.separator()) }

        guard collection.canPin else { return }
        let choose = NSMenuItem(title: collection.isFinder ? "固定文件夹…" : "固定项目…",
                                action: #selector(choosePinnedProject(_:)), keyEquivalent: "")
        choose.target = self
        choose.representedObject = collection
        menu.addItem(choose)
        if !recent.isEmpty {
            let pin = NSMenu()
            for project in recent { pin.addItem(row(project, action: #selector(pinProject(_:)))) }
            menu.addItem(withTitle: "从最近使用中固定", action: nil, keyEquivalent: "").submenu = pin
        }
        if !pins.isEmpty {
            let unpin = NSMenu()
            for project in pins { unpin.addItem(row(project, action: #selector(unpinProject(_:)))) }
            menu.addItem(withTitle: "取消固定", action: nil, keyEquivalent: "").submenu = unpin
        }
        menu.addItem(.separator())
    }

    @objc private func choosePinnedProject(_ sender: NSMenuItem) {
        guard let collection = sender.representedObject as? AppProjects else { return }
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
            guard response == .OK else { return }
            let skipped = panel.urls.filter { !collection.pin($0) }
            if !skipped.isEmpty {
                Self.showProjectError("未能固定以下项目", detail: skipped.map(\.path).joined(separator: "\n"))
            }
        }
    }

    @objc private func pinProject(_ sender: NSMenuItem) {
        guard let action = sender.representedObject as? ProjectAction else { return }
        if !action.collection.pin(action.project.url) {
            Self.showProjectError("项目已不可用", detail: action.project.url.path)
        }
    }

    @objc private func unpinProject(_ sender: NSMenuItem) {
        guard let action = sender.representedObject as? ProjectAction else { return }
        action.collection.unpin(action.project)
    }

    @objc private func menuOpenProject(_ sender: NSMenuItem) {
        guard let action = sender.representedObject as? ProjectAction else { return }
        guard action.project.isAvailable else {
            Self.showProjectError("项目已不可用", detail: action.project.url.path)
            return
        }
        let app = action.collection.app
        NSWorkspace.shared.open([action.project.url], withApplicationAt: app.url,
                                configuration: NSWorkspace.OpenConfiguration()) { _, error in
            if let error { DispatchQueue.main.async {
                Self.showProjectError("未能用 \(app.name) 打开项目", detail: error.localizedDescription)
            } }
        }
    }

    private static func showProjectError(_ title: String, detail: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.runModal()
    }
}
