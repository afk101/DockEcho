import AppKit
import ApplicationServices

/// Plain values only. A result has no AX handle or executable action.
struct MenuCommand: Equatable {
    let parents: [String]
    let name: String
    let shortcut: String?
    let enabled: Bool?

    var path: String { (parents + [name]).joined(separator: " › ") }
    var availability: String { enabled.map { $0 ? "可用" : "已停用" } ?? "状态未知" }

    func matches(_ terms: [Substring]) -> Bool {
        terms.allSatisfy { term in name.localizedStandardContains(term) || parents.contains { $0.localizedStandardContains(term) } }
    }

    /// AX defaults to Command, unlike NSEvent.ModifierFlags. Do not invent a
    /// shortcut from modifier bits alone: AppKit reports them even on plain items.
    static func equivalent(character: String?, key: Int?, modifiers: UInt32?) -> String? {
        guard let modifiers else { return nil }
        let flags = AXMenuItemModifiers(rawValue: modifiers)
        guard flags.subtracting([.control, .option, .shift, .noCommand]).isEmpty else { return nil }
        let symbol: String
        if let key, let special = MenuSearchLimits.keys[key] {
            symbol = special
        } else if let character, character.count == 1, let scalar = character.unicodeScalars.first,
                  !CharacterSet.controlCharacters.contains(scalar), scalar.properties.generalCategory != .privateUse {
            symbol = character == " " ? "空格" : character.uppercased()
        } else if let key, let label = ShortcutConstants.keyNames[key] {
            symbol = label
        } else { return nil }
        let prefix = (flags.contains(.control) ? "⌃" : "") + (flags.contains(.option) ? "⌥" : "")
            + (flags.contains(.shift) ? "⇧" : "") + (flags.contains(.noCommand) ? "" : "⌘")
        return prefix + symbol
    }
}

enum MenuSearchResult: Equatable {
    case commands([MenuCommand], partial: Bool)
    case unreadable, timedOut, noAccess
}

/// One bounded, read-only traversal on a worker. Only ask for children after
/// identifying the owning process, AX role and the menu's static parent label.
final class MenuSearchCatalog {
    private typealias L = MenuSearchLimits
    private let pid: pid_t
    private let cancelled: () -> Bool
    private let deadline = ProcessInfo.processInfo.systemUptime + L.scan
    private var remaining = L.nodes
    private var commands = [MenuCommand]()
    private var partial = false

    init(pid: pid_t, cancelled: @escaping () -> Bool) {
        self.pid = pid
        self.cancelled = cancelled
    }

    func read() -> MenuSearchResult {
        guard pid > 0, pid != getpid(), !cancelled() else { return .unreadable }
        guard AXIsProcessTrusted() else { return .noAccess }
        let app = AXUIElementCreateApplication(pid)
        guard prepare(app), let bar = AX.element(app, kAXMenuBarAttribute),
              check(bar, role: kAXMenuBarRole), let count = childCount(bar) else { return failure }
        for item in children(bar, count: count) {
            guard canVisit else { break }
            guard check(item, role: kAXMenuBarItemRole), let title = label(item) else { continue }
            guard Self.admits(title, root: true) else { continue }
            descend(item, path: [title], enabled: enabled(item))
        }
        guard !cancelled(), AXIsProcessTrusted() else { return .noAccess }
        guard !commands.isEmpty else { return failure }
        return .commands(commands, partial: partial || expired)
    }

    private var expired: Bool { ProcessInfo.processInfo.systemUptime >= deadline }
    private var failure: MenuSearchResult {
        if !AXIsProcessTrusted() { return .noAccess }
        return expired ? .timedOut : .unreadable
    }

    private var canVisit: Bool {
        guard remaining > 0, commands.count < L.commands, !expired, !cancelled() else {
            partial = true
            return false
        }
        remaining -= 1
        return true
    }

    private func prepare(_ item: AXUIElement) -> Bool {
        var owner: pid_t = 0
        let time = min(L.call, Float(deadline - ProcessInfo.processInfo.systemUptime))
        guard !cancelled(), time > 0, AXUIElementGetPid(item, &owner) == .success, owner == pid,
              AXUIElementSetMessagingTimeout(item, time) == .success else { partial = true; return false }
        return true
    }

    private func check(_ item: AXUIElement, role: String) -> Bool {
        guard prepare(item), AX.string(item, kAXRoleAttribute) == role else { partial = true; return false }
        return true
    }

    private func label(_ item: AXUIElement) -> String? {
        guard prepare(item), let text = AX.string(item, kAXTitleAttribute),
              text.utf8.count <= L.titleBytes, !text.contains("/"),
              text.rangeOfCharacter(from: .controlCharacters) == nil else { partial = true; return nil }
        let title = text.trimmingCharacters(in: .whitespaces)
        return title.isEmpty ? nil : title  // Separators.
    }

    static func admits(_ title: String, root: Bool) -> Bool {
        let name = title.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .…"))
        return (root ? L.roots : L.submenus).contains(name)
    }

    private func enabled(_ item: AXUIElement) -> Bool? {
        guard prepare(item), let flag = AX.bool(item, kAXEnabledAttribute) else { partial = true; return nil }
        return flag
    }

    private func childCount(_ item: AXUIElement) -> Int? {
        var count = 0
        guard prepare(item), AXUIElementGetAttributeValueCount(item, kAXChildrenAttribute as CFString, &count) == .success,
              count >= 0 else { partial = true; return nil }
        return count
    }

    private func children(_ item: AXUIElement, count: Int) -> [AXUIElement] {
        let length = min(count, L.perMenu, remaining)
        if length < count { partial = true }
        var list: CFArray?
        guard length > 0, prepare(item),
              AXUIElementCopyAttributeValues(item, kAXChildrenAttribute as CFString, 0, length, &list) == .success,
              let rows = list as? [AXUIElement], rows.count == length else { partial = true; return [] }
        return rows
    }

    private func descend(_ item: AXUIElement, path: [String], enabled parent: Bool?) {
        guard path.count < L.depth, let menu = children(item, count: 1).first,
              check(menu, role: kAXMenuRole), let count = childCount(menu) else { partial = true; return }
        for child in children(menu, count: count) {
            guard canVisit else { break }
            guard check(child, role: kAXMenuItemRole), let title = label(child),
                  let size = childCount(child) else { continue }
            if size > 0 {
                // A count is not a list. Never fetch even the first child of an
                // unrecognized submenu, in any language or at any depth.
                guard size == 1, Self.admits(title, root: false) else { partial = true; continue }
                descend(child, path: path + [title], enabled: Self.combined(parent, enabled(child)))
            } else {
                append(child, title: title, path: path, parent: parent)
            }
        }
    }

    static func combined(_ parent: Bool?, _ item: Bool?) -> Bool? {
        if parent == false || item == false { return false }
        return parent == nil || item == nil ? nil : true
    }

    private func append(_ item: AXUIElement, title: String, path: [String], parent: Bool?) {
        let keys = [kAXEnabledAttribute, kAXMenuItemCmdCharAttribute, kAXMenuItemCmdVirtualKeyAttribute,
                    kAXMenuItemCmdModifiersAttribute, kAXMenuItemCmdGlyphAttribute]
        var values: CFArray?
        guard prepare(item), AXUIElementCopyMultipleAttributeValues(item, keys as CFArray, [], &values) == .success,
              let fields = values as? [Any], fields.count == keys.count else { partial = true; return }
        let state = (fields[0] as? NSNumber)?.boolValue
        let character = fields[1] as? String
        let key = (fields[2] as? NSNumber)?.intValue
        let shortcut = MenuCommand.equivalent(character: character, key: key,
                                              modifiers: (fields[3] as? NSNumber)?.uint32Value)
        if state == nil || (shortcut == nil && (character?.isEmpty == false || key != nil || fields[4] is NSNumber)) {
            partial = true
        }
        commands.append(MenuCommand(parents: path, name: title, shortcut: shortcut, enabled: Self.combined(parent, state)))
    }
}
