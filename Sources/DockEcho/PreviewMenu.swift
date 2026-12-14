import AppKit

enum PreviewCommand {
    case minimize, restore, close, minimizeAll
    case arrange(WindowLayout)
    case undoTile(UInt)
    case move(CGDirectDisplayID)
}

struct PreviewPinMenu {
    let owner: WindowSearchApp
    let screen: NSScreen
    weak var controller: WindowPinController?
    let dismissPreview: (WindowInfo) -> Bool
}

private struct PinCommand {
    let revision: UInt
    let remove: UUID?
}

extension PreviewTileView {
    /// Query capabilities on demand, not once per tile on every hover over the Dock.
    func windowMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        guard let menuDelegate else { return menu }
        menu.delegate = menuDelegate
        let element = info.element
        let live = AX.string(element, kAXRoleAttribute) == kAXWindowRole
        let minimized = AX.bool(element, kAXMinimizedAttribute) ?? info.isMinimized
        let normal = live && !info.isFullScreen
        let movable = normal && AX.isSettable(element, kAXPositionAttribute)
        let resizable = movable && AX.isSettable(element, kAXSizeAttribute)

        @discardableResult
        func add(_ title: String, _ command: PreviewCommand, enabled: Bool) -> NSMenuItem {
            let item = menu.addItem(withTitle: title, action: #selector(performCommand(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = command
            item.isEnabled = enabled
            return item
        }

        if let pinMenu, let controller = pinMenu.controller, controller.enabled, pinMenu.owner.pid == info.pid {
            let pin = WindowPin(app: pinMenu.owner, element: info.element)
            let existing = controller.existing(pin)
            func pinItem(_ title: String, remove: UUID? = nil) {
                let item = menu.addItem(withTitle: title, action: #selector(performPin(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = PinCommand(revision: controller.revision, remove: remove)
                item.isEnabled = live
            }
            pinItem(existing == nil ? WindowPinDefaults.menuTitle : "修改临时别名…")
            if let existing { pinItem("取消固定", remove: existing.id) }
            menu.addItem(.separator())
        }

        add(minimized ? "还原窗口" : "最小化", minimized ? .restore : .minimize,
            enabled: normal && AX.isSettable(element, kAXMinimizedAttribute))
        add("关闭窗口", .close, enabled: live && AX.element(element, kAXCloseButtonAttribute) != nil)
        menu.addItem(.separator())
        add("填满本屏", .arrange(.maximize), enabled: resizable)
        add("在本屏左侧平铺", .arrange(.left), enabled: resizable)
        add("在本屏右侧平铺", .arrange(.right), enabled: resizable)
        if let ticket = tileUndoTicket?(info), resizable, !minimized {
            add(PreviewDefaults.undoTileTitle, .undoTile(ticket), enabled: true).toolTip = PreviewDefaults.undoTileHelp
        }
        if let preparePair {
            let command = resizable && !minimized ? preparePair.command(info) : nil
            let item = menu.addItem(withTitle: preparePair.side.menuTitle, action: #selector(performPair(_:)),
                                    keyEquivalent: "")
            item.target = self
            item.representedObject = command
            item.isEnabled = command != nil
            item.toolTip = command == nil
                ? "请选择本屏上另一扇能移动和调整大小的普通窗口。"
                : "所选窗口在\(preparePair.side.label)，当前窗口在\(preparePair.side.opposite.label)。"
        }
        menu.addItem(.separator())
        for (index, display) in PreviewDisplay.connected.enumerated() {
            add("移到屏幕 \(index + 1) · \(display.name)", .move(display.id), enabled: movable)
        }
        menu.addItem(.separator())
        add("最小化此应用的所有窗口", .minimizeAll, enabled: live)
        return menu
    }

    @objc private func performPair(_ item: NSMenuItem) {
        guard item.isEnabled, preparePair != nil,
              let command = item.representedObject as? WindowPairController.Command else { return }
        command.run(info)
    }

    @objc private func performPin(_ item: NSMenuItem) {
        guard item.isEnabled, let command = item.representedObject as? PinCommand,
              let pinMenu, let controller = pinMenu.controller, controller.enabled,
              command.revision == controller.revision, pinMenu.owner.pid == info.pid,
              pinMenu.dismissPreview(info) else { return }
        let pin = WindowPin(app: pinMenu.owner, element: info.element)
        if let id = command.remove {
            if controller.existing(pin)?.id == id { controller.remove(id) }
        } else {
            controller.show(on: pinMenu.screen, edit: pin)
        }
    }

    @objc private func performCommand(_ item: NSMenuItem) {
        guard item.isEnabled, let command = item.representedObject as? PreviewCommand else { return }
        onCommand?(command)
    }
}
