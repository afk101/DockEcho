import AppKit
import Combine

/// 菜单行持有本次请求，不持有副本。可见索引只用来核对右键来源。
@MainActor
final class CopyPinSwapMenu: NSObject {
    private typealias C = CopyPinSwapDefaults
    // 每一层都可能先收到演示保护通知。清空标题不会清空手动设置的辅助名称。
    private final class Choices: NSMenu {
        override func removeAllItems() {
            items.forEach { $0.setAccessibilityLabel(nil) }
            super.removeAllItems()
        }
    }

    private let request: PinSetStore.CopyPinSwap
    private let index: Int
    private weak var source: DockWindow?
    private weak var store: PinSetStore?
    private weak var parent: NSMenu?
    private weak var root: NSMenuItem?
    private weak var options: NSMenu?
    private var observers = Set<AnyCancellable>()
    var feedback: (NSScreen) -> Void = CopyPinSwapMenu.showFailure

    init?(in menu: NSMenu, at index: Int, icons: IconsView) {
        guard icons.defaults.bool(forKey: C.enabled), icons.items.indices.contains(index),
              let dock = icons.window as? DockWindow, dock.displayID != 0,
              let screen = ScreenGeometry.screen(withID: dock.displayID) else { return nil }
        let store = icons.panels.pinSets
        guard let request = store.copyPinSwap(for: icons.items[index], on: ScreenGeometry.displayKey(screen))
        else { return nil }
        self.request = request
        self.index = index
        source = dock
        self.store = store
        parent = menu
        super.init()
        let choices = submenu()
        guard choices.items.contains(where: { $0.action != nil }) else { return nil }
        let title = "\(C.menuTitle)（当前第 \(request.source + 1) 位）"
        let root = menu.addItem(withTitle: title, action: nil, keyEquivalent: "")
        root.submenu = choices
        options = choices
        self.root = root
        observe(dock, store)
    }

    private func shortened(_ text: String) -> String {
        let edge = CopyPinDefaults.nameEdge
        return text.count <= edge * 2 ? text : "\(text.prefix(edge))…\(text.suffix(edge))"
    }

    private func submenu() -> NSMenu {
        let menu = Choices(title: C.menuTitle)
        menu.autoenablesItems = false
        let name = request.group.name
        let heading = menu.addItem(withTitle: "「\(shortened(name))」· \(C.shared)", action: nil, keyEquivalent: "")
        heading.isEnabled = false
        heading.toolTip = name
        heading.setAccessibilityLabel("工具集：\(name)，\(C.shared)")
        menu.addItem(.separator())
        for slot in request.targets {
            let row = menu.addItem(withTitle: "", action: nil, keyEquivalent: "")
            configure(row, slot: slot)
        }
        if request.targets.count < request.group.applications.count {
            menu.addItem(.separator())
            menu.addItem(withTitle: C.limited, action: nil, keyEquivalent: "").isEnabled = false
        }
        return menu
    }

    private func configure(_ row: NSMenuItem, slot: Int) {
        let number = slot + 1
        row.isEnabled = false
        guard !request.isProtected(slot) else {
            row.title = "\(number)　受保护"
            return
        }
        let current = slot == request.source
        let available = request.canChoose(slot)
        let suffix = current ? "（当前）" : available ? "" : "（已失效）"
        let url = request.group.applications[slot].url
        let name = url.deletingPathExtension().lastPathComponent.components(separatedBy: .newlines).joined(separator: " ")
        row.title = "\(number)　\(shortened(name))\(suffix)"
        row.toolTip = url.path
        row.setAccessibilityLabel("第 \(number) 位，\(name)\(suffix)")
        if current { row.state = .on }
        guard available else { return }
        row.tag = slot
        row.representedObject = self
        row.target = self
        row.action = #selector(choose(_:))
        row.isEnabled = true
    }

    private func observe(_ dock: DockWindow, _ store: PinSetStore) {
        let center = NotificationCenter.default
        center.publisher(for: NSWindow.willCloseNotification, object: dock)
            .merge(with: center.publisher(for: NSApplication.didChangeScreenParametersNotification))
            .sink { [weak self] _ in self?.retire() }.store(in: &observers)
        store.changed.sink { [weak self] _ in self?.retire() }.store(in: &observers)
        center.publisher(for: UserDefaults.didChangeNotification, object: store.defaults)
            .sink { [weak self] _ in
                guard let self else { return }
                if store.copyPinSwap(for: self.request.item, on: self.request.display) != self.request {
                    self.retire()
                }
            }.store(in: &observers)
    }

    func retire() {
        observers.removeAll()
        let root = self.root, options = self.options
        self.root = nil
        self.options = nil
        root?.isHidden = true
        root?.title = ""
        options?.discardPrivateItems()
        root?.submenu = nil
    }

    @objc private func choose(_ sender: NSMenuItem) {
        guard let parent, let root, root.menu === parent, let options, root.submenu === options, sender.menu === options,
              sender.isEnabled, sender.representedObject as? CopyPinSwapMenu === self else { return }
        let slot = sender.tag
        retire()
        guard let source, let screen = ScreenGeometry.screen(withID: source.displayID),
              ScreenGeometry.displayKey(screen) == request.display,
              let icons = (source.contentView as? DockRootView)?.icons, icons.window === source,
              let store, icons.panels.pinSets === store, icons.items.indices.contains(index),
              icons.items[index] == request.item else { return }
        if !store.swap(request, with: slot) { feedback(screen) }
    }

    /// 只显示无私密内容的提示，不切换前台、不拦截鼠标。
    private static func showFailure(on screen: NSScreen) {
        let text = NSTextField(labelWithString: C.failed)
        let box = NSBox()
        box.boxType = .custom
        box.cornerRadius = PreviewPanelConstants.cornerRadius
        box.fillColor = .windowBackgroundColor
        box.borderColor = .separatorColor
        box.contentViewMargins = .zero
        let panel = DockPopoverPanel(content: box)
        panel.animationBehavior = .none
        panel.ignoresMouseEvents = true
        let size = text.fittingSize
        let rect = screen.visibleFrame
        let width = size.width + 2 * MoveNoticeLayout.horizontal
        let height = size.height + 2 * MoveNoticeLayout.vertical
        panel.setFrame(NSRect(x: rect.midX - width / 2, y: rect.maxY - MoveNoticeLayout.edge - height,
                              width: width, height: height), display: false)
        text.frame = box.bounds.insetBy(dx: MoveNoticeLayout.horizontal, dy: MoveNoticeLayout.vertical)
        box.addSubview(text)
        panel.orderFrontRegardless()
        NSAccessibility.post(element: panel, notification: .announcementRequested,
                             userInfo: [.announcement: C.failed, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        DispatchQueue.main.asyncAfter(deadline: .now() + MoveUndoDefaults.feedbackTime) { panel.close() }
    }
}
