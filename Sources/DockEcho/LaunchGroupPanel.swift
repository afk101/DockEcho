import SwiftUI
import Carbon.HIToolbox

private final class LaunchWindow: NSPanel {
    override func sendEvent(_ event: NSEvent) {
        // A native button can own focus instead of SwiftUI. Keep Escape local to this panel.
        if event.type == .keyDown, event.keyCode == kVK_Escape,
           event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty {
            close()
            return
        }
        super.sendEvent(event)
    }
}

/// Owned once by DockPanels, shared between the status item and all Finder copies.
@MainActor
final class LaunchGroupPanel: NSObject, NSWindowDelegate {
    private let store: LaunchGroupStore
    private let present: @MainActor (NSPanel) -> Void
    private var panel: NSPanel?

    init(store: LaunchGroupStore, present: @escaping @MainActor (NSPanel) -> Void = {
        NSApp.activate(ignoringOtherApps: true)
        $0.makeKeyAndOrderFront(nil)
    }) {
        self.store = store
        self.present = present
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(checkEnabled),
                                               name: UserDefaults.didChangeNotification, object: store.defaults)
    }

    @objc private func checkEnabled() {
        if !store.enabled { close() }
    }

    func show(on screen: NSScreen? = nil) {
        guard store.enabled else { return }
        let destination = screen ?? NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        guard let bounds = destination?.visibleFrame else { return }
        let window = panel ?? makeWindow()
        if !window.isVisible || window.screen != destination {
            let width = min(bounds.width, window.frame.width), height = min(bounds.height, window.frame.height)
            window.setFrame(NSRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2,
                                   width: width, height: height), display: false)
        }
        panel = window
        present(window)
    }

    private func makeWindow() -> NSPanel {
        let window = LaunchWindow(contentRect: NSRect(origin: .zero, size: LaunchGroupDefaults.panelSize),
                                  styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: true)
        window.title = LaunchGroupDefaults.title
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.level = .floating
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.animationBehavior = .none
        window.autorecalculatesKeyViewLoop = true
        window.delegate = self
        let content = NSHostingView(rootView: LaunchPanelContent(store: store))
        // The list scrolls. A different group or error row must not move the primary action.
        if #available(macOS 13.0, *) { content.sizingOptions = [] }
        window.contentView = content
        window.contentMinSize = LaunchGroupDefaults.minimumSize
        window.setContentSize(LaunchGroupDefaults.panelSize)
        return window
    }

    func close() { panel?.close() }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSPanel, window === panel else { return }
        panel = nil
        window.contentView = nil
    }
}

private struct LaunchPanelContent: View {
    @ObservedObject var store: LaunchGroupStore

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsWindowLayout.rowSpacing) {
            if let group = store.selected {
                HStack {
                    Text("启动组").font(.headline)
                    LaunchGroupPicker(store: store, group: group)
                }
                if group.entries.isEmpty {
                    message(LaunchGroupDefaults.emptyGroup)
                } else {
                    resources(group)
                    commands(group)
                }
            } else {
                message(store.unreadable ? LaunchGroupDefaults.damaged : "先到「DockEcho 设置 → 最近项目」新建一个启动组。")
            }
        }
        .padding(SettingsWindowLayout.rowInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.regularMaterial)
    }

    private func message(_ text: String) -> some View {
        Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func resources(_ group: LaunchGroup) -> some View {
        ScrollView {
            SettingsGroup {
                LaunchGroupEntries(store: store, group: group) { item in
                    let status = store.status[item.id]
                    if status == .confirmed {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                            .accessibilityLabel("已确认接收应用")
                    }
                    SettingsButton(title: status?.isOpening == true ? "打开中" : "打开",
                                   label: "单独打开 \(item.target.url.path)") {
                        store.open(.single(item.id), in: group.id)
                    }.disabled(status?.isOpening == true)
                }
            }
        }
        .id(group.id)
    }

    @ViewBuilder private func commands(_ group: LaunchGroup) -> some View {
        let retry = store.candidates(.retry).count
        let checked = store.candidates(.checked).count
        let busy = group.entries.contains { store.status[$0.id]?.isOpening == true }
        if retry > 0 {
            HStack {
                Text("\(retry) 项未确认").font(.callout).foregroundStyle(.red)
                Spacer()
                SettingsButton(title: "只重试失败项") { store.open(.retry, in: group.id) }
                    .fixedSize().disabled(busy)
            }
        }
        HStack {
            Text("已勾选 \(checked) / \(group.entries.count) 项").font(.callout).foregroundStyle(.secondary)
            Spacer()
            SettingsButton(title: "打开这组", prominent: true) { store.open(.checked, in: group.id) }
                .fixedSize().disabled(checked == 0 || busy)
        }
    }
}
