import AppKit
import ApplicationServices
import Carbon.HIToolbox

enum FinderTrash {
    // 只选访达的普通清倒命令。Option 变体会绕过确认，不能使用。
    static func matchesEmptyCommand(title: String?, key: Int?, modifiers: UInt32?) -> Bool {
        let label = title?.trimmingCharacters(in: CharacterSet(charactersIn: " .…"))
        return label == TrashMenuConstants.empty && key == kVK_Delete && modifiers == AXMenuItemModifiers.shift.rawValue
    }

    static func emptyCommand() -> AXUIElement? {
        guard let finder = NSRunningApplication.runningApplications(withBundleIdentifier: TrashMenuConstants.finderID).first,
              let name = finder.localizedName else { return nil }
        let app = AXUIElementCreateApplication(finder.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.5)
        guard let bar = AX.element(app, kAXMenuBarAttribute),
              let top = AX.children(bar).first(where: { AX.string($0, kAXTitleAttribute) == name }),
              let menu = AX.children(top).first else { return nil }
        return AX.children(menu).first { item in
            matchesEmptyCommand(title: AX.string(item, kAXTitleAttribute),
                key: (AX.attribute(item, kAXMenuItemCmdVirtualKeyAttribute) as? NSNumber)?.intValue,
                modifiers: (AX.attribute(item, kAXMenuItemCmdModifiersAttribute) as? NSNumber)?.uint32Value)
        }
    }

    /// Observe Finder's ordinary Empty Trash command without opening a menu or invoking it.
    static func isFull() -> Bool? {
        emptyCommand().flatMap { AX.bool($0, kAXEnabledAttribute) }
    }

    static func requestEmpty(_ item: DockItem) {
        if let command = emptyCommand() {
            guard AX.bool(command, kAXEnabledAttribute) == true else { return }
            if AX.perform(command, kAXPressAction) { return }
        }
        // 无辅助功能权限或菜单不匹配时，只打开系统废纸篓，让用户在访达中操作。
        DockActions.activate(item)
    }
}
