import SwiftUI

/// 不嵌入会监听悬停、拖放和应用切换的 IconsView。只画固定样例，不实例化副本。
struct DockAppearancePreview: View {
    let style: DockStyle
    let showIndicators: Bool
    let activeMark: ActiveAppMark
    let badge: NotificationBadgeMode
    var iconSpacing = DockIconSpacing.standard
    var magnification: String?
    var scope = ShelfEditor.global
    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var scale
    @State private var background: ColorScheme?

    private var metrics: DockMetrics { DockPreviewSample.metrics }

    private var shelfScheme: ColorScheme {
        switch style.appearance.theme {
        case .system: return scheme
        case .light: return .light
        case .dark: return .dark
        }
    }

    private var summary: String {
        let theme = shelfScheme == .dark ? "深色" : "浅色"
        let material = style.usesSolidShelf ? "实色" : "半透明 \(Int((style.shelfOpacity * 100).rounded()))%"
        let border = style.shelfOpacity == 0 ? "底板已隐藏" : style.effectiveShelfBorder.label
        let sample = "\(iconSpacing.label)间距 · 固定 \(Int(metrics.base)) 点示例，非实际尺寸"
        let hover = magnification.map { "\n本屏悬停放大：\($0)" } ?? ""
        return "\(scope) · \(theme) · \(material) · \(border)\n\(sample)\(hover)"
    }

    var body: some View {
        let selection = Binding(get: { background ?? scheme }, set: { background = $0 })
        SettingsRow("外观预览", detail: summary) {
            Picker("示例背景", selection: selection) {
                Text("浅色背景").tag(ColorScheme.light)
                Text("深色背景").tag(ColorScheme.dark)
            }
            .labelsHidden().pickerStyle(.segmented)
            .frame(width: DisplayPreferenceConstants.displayPickerWidth)
            .accessibilityHint("仅切换预览背景，不改变副本。")
        }
        HStack(spacing: iconSpacing.gap(for: metrics.base)) {
            ForEach(DockPreviewSample.items, id: \.id) { item in
                tile(item)
            }
        }
        .environment(\.colorScheme, shelfScheme)
        .padding(.horizontal, metrics.hPad)
        .frame(height: metrics.shelfThickness, alignment: .bottom)
        .background(SampleShelf(style: style))
        .frame(maxWidth: .infinity)
        .padding(.vertical, SettingsWindowLayout.rowInset)
        .background {
            LinearGradient(colors: [.teal, .blue, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing)
                .opacity(DockPreviewSample.backdropOpacity)
                .background(selection.wrappedValue == .dark ? Color.black : Color.white)
                .clipShape(RoundedRectangle(cornerRadius: SettingsWindowLayout.groupRadius, style: .continuous))
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isImage)
        .accessibilityLabel("程序坞外观模拟图，图标大小和位置固定")
        .transaction { $0.disablesAnimations = true; $0.animation = nil }
    }

    private func tile(_ item: DockItem) -> some View {
        let mark = item.id == DockPreviewSample.messages.id ? badge.badge(for: DockPreviewSample.notifications) : nil
        let front = item.id == DockPreviewSample.front.id
        return ZStack(alignment: .bottom) {
            ZStack {
                if let image = IconCache.raster(for: item, points: metrics.base, scale: scale, mark: mark) {
                    Image(decorative: image, scale: scale).resizable()
                }
                if front, style.appearance.showsWindowCounts, let count = DockPreviewSample.windowCount {
                    Image(decorative: count, scale: scale).resizable()
                }
            }
            .frame(width: metrics.base, height: metrics.base)
            .padding(.bottom, metrics.iconEdge)
            if item.isRunning && showIndicators {
                let ink = Color(nsColor: style.indicatorInk).opacity(DisplayPreferenceConstants.indicatorOpacity)
                let width = front && activeMark != .dot ? metrics.markLength : metrics.dotDiameter
                Capsule().fill(front && activeMark == .accentLine ? Color.accentColor : ink)
                    .frame(width: width, height: metrics.dotDiameter)
                    .padding(.bottom, metrics.dotEdge)
            }
        }
    }
}

private struct SampleShelf: NSViewRepresentable {
    let style: DockStyle

    func makeNSView(context: Context) -> DockShelfView {
        let shelf = DockShelfView()
        shelf.blendingMode = .withinWindow
        return shelf
    }

    func updateNSView(_ shelf: DockShelfView, context: Context) {
        shelf.appearance = style.appearance.theme.override
        shelf.configure(style: style, metrics: DockPreviewSample.metrics)
    }
}
