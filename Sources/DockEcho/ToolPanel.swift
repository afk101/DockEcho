import SwiftUI

/// Created only on request. Releasing the content on close stops the clock and any visible tools.
@MainActor
final class ToolPanel: NSObject, NSWindowDelegate {
    static let shared = ToolPanel()
    private var panel: NSPanel?

    func show(on screen: NSScreen? = nil) {
        guard UserDefaults.standard.bool(forKey: ToolPreferences.enabledKey),
              let target = screen ?? NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
                ?? NSScreen.main else { return }
        let window = panel ?? makePanel()
        panel = window
        if !window.isVisible || window.screen != target {
            let visible = target.visibleFrame
            window.setFrameOrigin(NSPoint(x: visible.midX - window.frame.width / 2,
                                          y: visible.midY - window.frame.height / 2))
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func makePanel() -> NSPanel {
        let window = NSPanel(contentRect: .zero, styleMask: [.titled, .closable],
                             backing: .buffered, defer: true)
        window.title = ToolLayout.title
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.level = .floating
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.delegate = self
        let view = NSHostingView(rootView: ToolsContent())
        window.contentView = view
        window.setContentSize(view.fittingSize)
        return window
    }

    func close() { panel?.close() }

    func windowWillClose(_ notification: Notification) {
        panel = nil
    }
}

private struct ToolsContent: View {
    @AppStorage(ToolPreferences.enabledKey) private var enabled = false
    @AppStorage(ToolPreferences.clockKey) private var clock = ToolPreferences.showsClock

    var body: some View {
        VStack(spacing: ToolLayout.gap) {
            if clock {
                LocalClock()
            } else {
                Text("在 DockEcho 设置中选择要显示的小工具。")
                    .foregroundStyle(.secondary)
                    .padding()
            }
        }
        .padding(ToolLayout.margin)
        .frame(width: ToolLayout.panelWidth)
        .onExitCommand { ToolPanel.shared.close() }
        .onChange(of: enabled) { if !$0 { ToolPanel.shared.close() } }
    }
}

private struct LocalClock: View {
    @AppStorage(ToolPreferences.secondsKey) private var seconds = false

    var body: some View {
        let start = Calendar.current.dateInterval(of: .minute, for: Date())?.start ?? Date()
        TimelineView(.periodic(from: start, by: seconds ? 1 : 60)) { time in
            HStack(alignment: .center) {
                Text(time.date, format: Date.FormatStyle(date: .omitted, time: seconds ? .standard : .shortened))
                    .font(.system(size: ToolLayout.clockSize, weight: .medium, design: .rounded))
                    .monospacedDigit()
                Spacer()
                Text(time.date, format: .dateTime.month().day().weekday().locale(ToolLayout.locale))
                    .font(.headline)
                    .foregroundStyle(.secondary)
            }
            .padding(ToolLayout.margin)
            .background(Color.accentColor.opacity(0.09), in: RoundedRectangle(cornerRadius: ToolLayout.radius))
        }
    }
}
