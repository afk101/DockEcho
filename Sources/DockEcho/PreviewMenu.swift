import AppKit

enum PreviewCommand {
    case minimize, restore, close, minimizeAll
    case arrange(WindowLayout)
    case move(CGDirectDisplayID)
}

extension PreviewTileView {
    /// Query capabilities on demand, not once per tile on every hover over the Dock.
    func windowMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = menuDelegate
        let element = info.element
        let live = AX.string(element, kAXRoleAttribute) == kAXWindowRole
        let minimized = AX.bool(element, kAXMinimizedAttribute) ?? info.isMinimized
        let normal = live && !info.isFullScreen
        let movable = normal && AX.isSettable(element, kAXPositionAttribute)
        let resizable = movable && AX.isSettable(element, kAXSizeAttribute)

        func add(_ title: String, _ command: PreviewCommand, enabled: Bool) {
            let item = menu.addItem(withTitle: title, action: #selector(performCommand(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = command
            item.isEnabled = enabled
        }

        add(minimized ? "还原窗口" : "最小化", minimized ? .restore : .minimize,
            enabled: normal && AX.isSettable(element, kAXMinimizedAttribute))
        add("关闭窗口", .close, enabled: live && AX.element(element, kAXCloseButtonAttribute) != nil)
        menu.addItem(.separator())
        add("填满本屏", .arrange(.maximize), enabled: resizable)
        add("在本屏左侧平铺", .arrange(.left), enabled: resizable)
        add("在本屏右侧平铺", .arrange(.right), enabled: resizable)
        menu.addItem(.separator())
        for (index, display) in PreviewDisplay.connected.enumerated() {
            add("移到屏幕 \(index + 1) · \(display.name)", .move(display.id), enabled: movable)
        }
        menu.addItem(.separator())
        add("最小化此应用的所有窗口", .minimizeAll, enabled: live)
        return menu
    }

    @objc private func performCommand(_ item: NSMenuItem) {
        guard item.isEnabled, let command = item.representedObject as? PreviewCommand else { return }
        onCommand?(command)
    }
}
