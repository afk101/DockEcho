import SwiftUI

/// 两个固定图标也能在没有副本时试用。点击或按空格可以重试，不循环播放。
@MainActor
struct HoverNameSample: View {
    let mode: HoverNameMode
    @State private var dwell = HoverNameDwell()
    @State private var shown: Int?
    @State private var overSample = false
    private typealias Style = HoverNameStyle

    var body: some View {
        HStack(spacing: 0) {
            Text("示例").font(.callout).foregroundStyle(.secondary)
                .padding(.trailing, SettingsWindowLayout.labelGap)
            HStack(spacing: 0) {
                sample(0, DockPreviewSample.front, Style.shortSample)
                sample(1, DockPreviewSample.photos, Style.longSample)
            }
            .onHover { inside in
                if !inside { overSample = false; dwell.cancel(); shown = nil }
            }
            if let shown {
                Text(shown == 0 ? Style.shortSample : Style.longSample)
                    .lineLimit(1).truncationMode(.middle)
                    .foregroundColor(.white)
                    .padding(.horizontal, Style.padding.width)
                    .padding(.vertical, Style.padding.height)
                    .background(Color(white: Style.white), in: RoundedRectangle(cornerRadius: Style.radius))
                    .padding(.leading, SettingsWindowLayout.labelGap)
            }
            Spacer(minLength: 0)
        }
        .frame(height: SettingsWindowLayout.iconSize + SettingsWindowLayout.iconGap)
        .onAppear { show(0) }
        .onChange(of: mode) { _ in dwell.cancel(); show(0) }
        .onDisappear { dwell.cancel() }
        .transaction { $0.disablesAnimations = true; $0.animation = nil }
    }

    private func sample(_ index: Int, _ item: DockItem, _ name: String) -> some View {
        Button {
            dwell.cancel()
            show(index)
        } label: {
            Image(nsImage: IconCache.image(for: item)).resizable()
                .frame(width: SettingsWindowLayout.iconSize, height: SettingsWindowLayout.iconSize)
                .padding(SettingsWindowLayout.labelGap)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("试用悬停名称：\(name)")
        .accessibilityHint(mode.detail)
        .onHover { inside in
            guard inside else { return }
            if !overSample { dwell.cancel(); overSample = true }
            show(index)
        }
    }

    private func show(_ index: Int) {
        dwell.move(to: index, mode: mode, visible: shown != nil) { shown = dwell.ready }
        shown = dwell.ready
    }
}

/// 仅在指针进出时等一次。换向、换设置或离开页面由 SwiftUI 取消等待，不启动副本或动画。
struct AutohideSample: View {
    let reveal: TimeInterval
    let retract: TimeInterval
    @State private var inside = false
    @State private var shown = false

    var body: some View {
        HStack(spacing: SettingsWindowLayout.iconGap) {
            Text("在这里停留，再移开").font(.callout).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            HStack(spacing: SettingsWindowLayout.labelGap) {
                ForEach(DockPreviewSample.items.prefix(3), id: \.id) { item in
                    Image(nsImage: IconCache.image(for: item)).resizable()
                        .frame(width: SettingsWindowLayout.iconSize, height: SettingsWindowLayout.iconSize)
                }
            }
            .opacity(shown ? 1 : 0)
        }
        .padding(SettingsWindowLayout.labelGap)
        .frame(width: DisplayPreferenceConstants.controlWidth)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: SettingsWindowLayout.iconRadius))
        .contentShape(Rectangle())
        .accessibilityHidden(true)
        .onHover { inside = $0 }
        .task(id: inside) { [inside] in
            guard inside != shown,
                  let ns = UInt64(exactly: ((inside ? reveal : retract) * Double(NSEC_PER_SEC)).rounded()) else { return }
            if ns > 0 { try? await Task.sleep(nanoseconds: ns) }
            if !Task.isCancelled { shown = inside }
        }
    }
}

/// 用固定的示意屏幕和色条表达方位，不创建副本，也不读取图标、窗口或桌面。
struct DockPlacementPreview: View {
    let edge: DockOrientation
    let alignment: DockAlignment
    let distance: Int
    let layout: DockWindow.IconLayout?

    private var effective: DockAlignment { layout?.coversNative == true ? .center : alignment }
    private var gap: Int { layout?.edgeDistance ?? distance }
    private var fills: Bool { layout?.fillsEdge == true }

    private var summary: String {
        let side: String = switch edge {
        case .bottom: "底部"
        case .left: "左侧"
        case .right: "右侧"
        }
        let position = effective == .center ? "居中" : "靠" + effective.label(on: edge)
        return "\(side) · \(fills ? "铺满" : position) · \(gap) 点"
    }

    private var detail: String {
        let fixed = "固定居中、距边 \(DockEdgeDistance.initial) 点"
        if layout?.coversNative == true { return "同屏替代时\(fixed)。所选值已保留。" }
        if gap != distance { return "本屏空间不足，暂时缩小间隙。所选值已保留。" }
        if fills { return "底板已占满可用边长。缩短后恢复所选对齐。" }
        return "从屏边量到底板外沿。与系统程序坞同屏时\(fixed)。"
    }

    var body: some View {
        let size = DockPreviewSample.displaySize
        let menu = DockPreviewSample.menuHeight
        let area = NSRect(x: 0, y: 0, width: size.width, height: size.height - menu)
        let span = edge.length(of: area)
        let length = fills ? span : span * DockPreviewSample.railFraction
        let rail = edge.strip(in: area, start: effective.offset(in: span - length), length: length,
                              distance: CGFloat(gap) * DockPreviewSample.gapScale,
                              thickness: DockPreviewSample.railThickness)
        let shape = RoundedRectangle(cornerRadius: SettingsWindowLayout.iconRadius, style: .continuous)
        SettingsRow("布局示意：\(summary)", detail: detail) {
            ZStack(alignment: .top) {
                LinearGradient(colors: [.teal.opacity(0.2), .indigo.opacity(0.18)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Rectangle().fill(.secondary.opacity(0.22)).frame(height: menu)
                Capsule().fill(Color.accentColor)
                    .frame(width: rail.width, height: rail.height)
                    .position(x: rail.midX, y: size.height - rail.midY)
            }
            .frame(width: size.width, height: size.height)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color(nsColor: .separatorColor)))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .transaction { $0.disablesAnimations = true; $0.animation = nil }
    }
}

/// 两处示例共用同一组虚构状态，不查询正在运行的进程。
private struct SampleMark: View {
    let item: DockItem
    let metrics: DockMetrics
    let ink: Color
    let running: RunningAppMark
    let active: ActiveAppMark

    var body: some View {
        if item.id == DockPreviewSample.hidden.id && running == .hollowWhenHidden {
            Circle().strokeBorder(ink, lineWidth: metrics.ringStroke)
                .frame(width: metrics.ringDiameter, height: metrics.ringDiameter)
                .padding(.bottom, metrics.ringEdge)
        } else if item.isRunning {
            let front = item.id == DockPreviewSample.front.id
            let width = front && active != .dot ? metrics.markLength : metrics.dotDiameter
            Capsule().fill(front && active == .accentLine ? Color.accentColor : ink)
                .frame(width: width, height: metrics.dotDiameter)
                .padding(.bottom, metrics.dotEdge)
        }
    }
}

struct RunningMarkSample: View {
    let showIndicators: Bool
    let runningMark: RunningAppMark
    let activeMark: ActiveAppMark

    var body: some View {
        HStack(spacing: 0) {
            sample(DockPreviewSample.photos, "未运行")
            sample(DockPreviewSample.messages, "运行")
            sample(DockPreviewSample.hidden, "已隐藏")
            sample(DockPreviewSample.front, "前台")
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(showIndicators
            ? "示例：未运行无标记，运行实心，已隐藏\(runningMark == .original ? "实心" : "空心")，前台\(activeMark.label)"
            : "示例：运行指示已关闭")
        .transaction { $0.disablesAnimations = true; $0.animation = nil }
    }

    private func sample(_ item: DockItem, _ label: String) -> some View {
        let metrics = DockMetrics(settings: DockSettings(tileSize: SettingsWindowLayout.iconSize))
        return VStack(spacing: SettingsWindowLayout.labelGap) {
            ZStack(alignment: .bottom) {
                Image(nsImage: IconCache.image(for: item)).resizable()
                    .frame(width: metrics.base, height: metrics.base)
                    .padding(.bottom, metrics.iconEdge)
                if showIndicators {
                    SampleMark(item: item, metrics: metrics, ink: .primary, running: runningMark, active: activeMark)
                }
            }
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

/// 不嵌入会监听悬停、拖放和应用切换的 IconsView。只画固定样例，不实例化副本。
struct DockAppearancePreview: View {
    let style: DockStyle
    let showIndicators: Bool
    let activeMark: ActiveAppMark
    let badge: NotificationBadgeMode
    var runningMark = RunningAppMark.original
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
                SampleMark(item: item, metrics: metrics, ink: ink, running: runningMark, active: activeMark)
            }
        }
    }
}

private struct SampleShelf: NSViewRepresentable {
    let style: DockStyle

    func makeCoordinator() -> DockShelfView { DockShelfView() }

    func makeNSView(context: Context) -> NSView {
        // 底板与投影共享这一层，不把阴影加到 SwiftUI 的图标或示例背景上。
        let host = NSView()
        host.wantsLayer = true
        host.layer?.masksToBounds = false
        let shelf = context.coordinator
        shelf.blendingMode = .withinWindow
        shelf.autoresizingMask = [.width, .height]
        host.addSubview(shelf)
        return host
    }

    func updateNSView(_ host: NSView, context: Context) {
        let shelf = context.coordinator
        shelf.appearance = style.appearance.theme.override
        shelf.configure(style: style, metrics: DockPreviewSample.metrics)
    }
}
