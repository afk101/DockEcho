import SwiftUI

/// 原生色井的每次 action 都已提交。关闭面板不再写入，也不撤销已选颜色。
struct ShelfColorWell: NSViewRepresentable {
    @Binding var selection: DockShelfTint.SRGB

    final class Well: NSColorWell {
        var selection: Binding<DockShelfTint.SRGB>?

        @objc func commitColor() {
            guard isEnabled, window != nil, let selection else { return }
            guard let rgb = DockShelfTint.SRGB.from(color) else {
                color = selection.wrappedValue.color
                return
            }
            if selection.wrappedValue != rgb { selection.wrappedValue = rgb }
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if let window {
                NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: window)
                closePanel()
            }
            if let newWindow {
                NotificationCenter.default.addObserver(self, selector: #selector(closePanel),
                                                       name: NSWindow.willCloseNotification, object: newWindow)
            }
            super.viewWillMove(toWindow: newWindow)
        }

        /// 切换页面、开启演示保护和关闭可复用设置窗时，只收起自己接管的面板。
        @objc fileprivate func closePanel() {
            guard isActive else { return }
            deactivate()
            NSColorPanel.shared.orderOut(nil)
        }
    }

    func makeNSView(context: Context) -> Well {
        let well = Well()
        if #available(macOS 14, *) { well.supportsAlpha = false }
        well.setAccessibilityLabel(ShelfTintDefaults.colorTitle)
        well.target = well
        well.action = #selector(Well.commitColor)
        return well
    }

    func updateNSView(_ well: Well, context: Context) {
        well.isEnabled = context.environment.isEnabled
        if !well.isEnabled { well.closePanel() }
        well.selection = $selection
        if DockShelfTint.SRGB.from(well.color) != selection { well.color = selection.color }
    }
}
