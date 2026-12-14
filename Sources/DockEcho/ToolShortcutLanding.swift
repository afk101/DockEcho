import Carbon.HIToolbox
import SwiftUI

/// 每次按键生成新请求。只读取当时的选择，组件关闭时不写回偏好。
struct ToolShortcutLanding: Identifiable {
    let id = UUID()
    let displayID: CGDirectDisplayID
    let destination: ToolDestination
    let notice: String?

    init(displayID: CGDirectDisplayID, defaults: UserDefaults) {
        self.displayID = displayID
        let choice = defaults.toolShortcutDestination
        let available: Bool
        switch choice {
        case .top: available = true
        case .audioOutput: available = defaults.bool(forKey: ToolPreferences.audioOutputKey)
        case .launcher: available = defaults.bool(forKey: ToolPreferences.launcherKey)
        }
        destination = available ? choice : .top
        notice = available ? nil : "“\(choice.title)”未开启，已回到顶部。"
    }
}

@MainActor
final class ToolPanelNavigation: ObservableObject {
    @Published var request: ToolShortcutLanding?
    private var focused: UUID?
    private var scrolled: UUID?

    /// 定位只消费一次。读数到达时，用户可能已经切到其他控件或关闭了面板。
    func position(_ marker: NSView, for landing: ToolShortcutLanding, waiting: Bool) {
        guard request?.id == landing.id, scrolled != landing.id, let window = marker.window else { return }
        if focused != landing.id {
            focused = landing.id
            window.makeFirstResponder(marker)
        }
        guard !waiting, window.firstResponder === marker, let scroll = marker.enclosingScrollView,
              let document = scroll.documentView else { return }
        scrolled = landing.id
        // 对齐整个焦点框而非卡片正文，避免紧凑窗口裁掉上边缘。
        let y = marker.convert(marker.bounds, to: document).minY - ToolLayout.gap / 2
        let clip = scroll.contentView
        clip.scroll(to: NSPoint(x: 0, y: max(0, min(y, document.bounds.height - clip.bounds.height))))
        scroll.reflectScrolledClipView(clip)
    }
}

/// 落点本身不执行任何操作；由用户继续选择设备或启动应用。
struct ToolShortcutFocus: NSViewRepresentable {
    let navigation: ToolPanelNavigation
    let request: ToolShortcutLanding
    let waiting: Bool

    func makeNSView(context: Context) -> Marker {
        let view = Marker()
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.group)
        return view
    }

    func updateNSView(_ view: Marker, context: Context) {
        view.setAccessibilityLabel(request.notice ?? "小工具，\(request.destination.title)")
        view.setAccessibilityHelp(request.destination.focusHelp)
        view.target = self
    }

    final class Marker: NSView {
        var target: ToolShortcutFocus? {
            didSet { schedulePosition() }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            schedulePosition()
        }

        // SwiftUI 可能先更新背景，隔一轮布局才把它挂到窗口。两种顺序都只消费同一请求。
        private func schedulePosition() {
            guard window != nil else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, let target = self.target else { return }
                target.navigation.position(self, for: target.request, waiting: target.waiting)
            }
        }

        override var acceptsFirstResponder: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func becomeFirstResponder() -> Bool { needsDisplay = true; return true }
        override func resignFirstResponder() -> Bool { needsDisplay = true; return true }

        override func draw(_ dirtyRect: NSRect) {
            guard window?.firstResponder === self else { return }
            let width = ToolLayout.focusStroke
            let path = NSBezierPath(roundedRect: bounds.insetBy(dx: width / 2, dy: width / 2),
                                    xRadius: ToolLayout.radius, yRadius: ToolLayout.radius)
            path.lineWidth = width
            NSColor.controlAccentColor.setStroke()
            path.stroke()
        }

        override func keyDown(with event: NSEvent) {
            switch Int(event.keyCode) {
            case kVK_Escape: window?.performClose(nil)
            case kVK_Tab:
                moveFocus(backward: event.modifierFlags.contains(.shift))
            default: super.keyDown(with: event)
            }
        }

        private func moveFocus(backward: Bool) {
            guard let window else { return }
            if backward {
                window.selectPreviousKeyView(self)
            } else if let root = enclosingScrollView?.documentView, let control = firstControl(in: root) {
                window.makeFirstResponder(control)
            } else {
                window.selectNextKeyView(self)
            }
            guard let next = window.firstResponder as? NSView, next !== self,
                  let document = enclosingScrollView?.documentView else { return }
            let rect = next.convert(next.bounds, to: document)
            document.scrollToVisible(rect.insetBy(dx: 0, dy: -ToolLayout.gap))
        }

        /// 系统未开启全键盘导航时，Tab 默认会跳过声音卡片的原生按钮。
        private func firstControl(in view: NSView) -> NSControl? {
            if let control = view as? NSControl, control.isEnabled, control.acceptsFirstResponder,
               !control.isHiddenOrHasHiddenAncestor, !(control is NSScroller) {
                let frame = control.convert(control.bounds, to: self)
                if bounds.contains(NSPoint(x: frame.midX, y: frame.midY)) { return control }
            }
            for child in view.subviews {
                if let found = firstControl(in: child) { return found }
            }
            return nil
        }
    }
}
