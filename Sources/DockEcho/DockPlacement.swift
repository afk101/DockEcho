import AppKit

extension DockOrientation {
    /// 图标从左向右或从上往下排列，距边则始终从物理屏边向内量。
    func length(of rect: NSRect) -> CGFloat { self == .bottom ? rect.width : rect.height }

    func strip(in rect: NSRect, start: CGFloat, length: CGFloat, distance: CGFloat, thickness: CGFloat) -> NSRect {
        switch self {
        case .bottom:
            return NSRect(x: rect.minX + start, y: rect.minY + distance, width: length, height: thickness)
        case .left, .right:
            let x = self == .left ? rect.minX + distance : rect.maxX - distance - thickness
            return NSRect(x: x, y: rect.maxY - start - length, width: thickness, height: length)
        }
    }
}

struct DockPlacement {
    let screen: NSRect
    let visible: NSRect
    let edge: DockOrientation
    let coversNative: Bool
    // setFrame 会取整。留位、唤出、预览和重叠都使用 AppKit 布局后的同一块底板。
    var shelf = NSRect.zero

    /// 主轴避开菜单栏等保留区。切勿把 visibleFrame 的近端当作物理屏边。
    private var usable: NSRect {
        let area = screen.intersection(visible)
        if coversNative || area.isEmpty { return screen }
        switch edge {
        case .bottom: return NSRect(x: area.minX, y: screen.minY, width: area.width, height: area.maxY - screen.minY)
        case .left: return NSRect(x: screen.minX, y: area.minY, width: area.maxX - screen.minX, height: area.height)
        case .right: return NSRect(x: area.minX, y: area.minY, width: screen.maxX - area.minX, height: area.height)
        }
    }

    var available: CGFloat { edge.length(of: usable) }
    private var depth: CGFloat { edge == .bottom ? usable.height : usable.width }

    func fitted(_ request: DockSettings, items: [DockItem]) -> DockSettings {
        var settings = DockMetrics.fitted(request, items: items, available: available)
        if coversNative {
            // 同屏替代必须保持旧的居中位置与离边距离，不改变底图采样区域。
            settings.alignment = .center
            settings.edgeDistance = DockEdgeDistance.initial
            settings.revealDelay = .system
            settings.seamDwell = nil
            settings.retractDelay = .ms150
        } else {
            let thickness = DockMetrics(settings: settings).shelfThickness
            if thickness > depth {
                settings.tileSize = max(DisplayPreferenceConstants.iconSizes.lowerBound,
                                        floor(settings.tileSize * depth / thickness))
            }
            let spare = max(0, depth - DockMetrics(settings: settings).shelfThickness)
            settings.edgeDistance = min(settings.edgeDistance, Int(spare))
        }
        return settings
    }

    func panel(_ metrics: DockMetrics, items: [DockItem]) -> NSRect {
        let length = min(available, metrics.windowLength(items))
        let distance = CGFloat(metrics.settings.edgeDistance)
        let thickness = min(metrics.thickness, coversNative ? depth : depth - distance)
        let start = metrics.settings.alignment.offset(in: available - length)
        return edge.strip(in: usable, start: start, length: length, distance: distance, thickness: thickness)
    }

    var inset: CGFloat {
        switch edge {
        case .bottom: return shelf.maxY - screen.minY
        case .left: return shelf.maxX - screen.minX
        case .right: return screen.maxX - shelf.minX
        }
    }

    /// 只延伸到物理屏边；保持区不参与点击或重叠采样。
    func band(along rect: NSRect, depth: CGFloat, extra: CGFloat = 0) -> NSRect {
        let start = edge == .bottom ? rect.minX - screen.minX : screen.maxY - rect.maxY
        return edge.strip(in: screen, start: start - extra, length: edge.length(of: rect) + extra * 2,
                          distance: 0, thickness: depth).intersection(usable)
    }

    /// 同样是接缝（或外露），可能已换段。保留布局，避免重排或邻屏更换后沿用旧计时。
    struct RevealSegment: Equatable {
        let layout: [CGDirectDisplayID: NSRect]
        let span: Range<CGFloat>
        let shared: Bool
    }

    /// 只在唤出带内调用。按真实接边的投影端点分段，与 CGRect.contains 一样左闭右开。
    func revealSegment(at point: NSPoint, layout: [CGDirectDisplayID: NSRect]) -> RevealSegment {
        let position = edge == .bottom ? point.x : point.y
        let origin = edge == .bottom ? screen.minX : screen.minY
        let limit = edge == .bottom ? screen.maxX : screen.maxY
        var lower = origin, upper = limit
        var shared = false
        for other in layout.values where !other.isEmpty {
            switch edge {
            case .bottom: guard other.maxY == screen.minY else { continue }
            case .left: guard other.maxX == screen.minX else { continue }
            case .right: guard other.minX == screen.maxX else { continue }
            }
            let start = max(origin, edge == .bottom ? other.minX : other.minY)
            let end = min(limit, edge == .bottom ? other.maxX : other.maxY)
            guard start < end else { continue }
            if position < start {
                upper = min(upper, start)
            } else if position >= end {
                lower = max(lower, end)
            } else {
                lower = max(lower, start)
                upper = min(upper, end)
                shared = true
            }
        }
        return RevealSegment(layout: layout, span: lower..<upper, shared: shared)
    }
}

extension DockMetrics {
    /// 用同一组静止中心计算高斯距离和锚点。指针在相邻格之间移动时保持连续放大，
    /// 只在进入和退出时用 hover 插值，不让两端留白把整行推到相邻格。
    func layout(_ items: [DockItem], length: CGFloat, depth: CGFloat, pointer: CGFloat, hover: CGFloat,
                centerTiles: Bool) -> [(center: CGFloat, size: CGFloat)] {
        let (centers, total) = baseLayout(items)
        // 沿用普通居中副本的首格偏移；同屏替代、翻页和靠边时两端留白相同。
        let inset = max(0, hPad - spacing / 2)
        let original = settings.alignment == .center && !centerTiles && total <= length
        let origin = start(of: total, in: length) - (original ? inset : 0)
        let peak = min(base * maxScale, depth - iconEdge)
        guard hover > 0, peak > base else {
            return items.indices.map { (origin + centers[$0], width(of: items[$0])) }
        }

        // 把每格的增量按指针在格内的位置分到两侧。靠边时优先向有空间的一侧放大。
        // 只压缩各侧放不下的增量，不整体平移，否则静止的指针会突然命中邻格。
        let sigma = base * 1.1
        var before: CGFloat = 0, after: CGFloat = 0
        let growth: [(before: CGFloat, after: CGFloat)] = items.indices.map { i in
            guard items[i].isTile else { return (0, 0) }
            let d = pointer - (origin + centers[i])
            let amount = (peak - base) * exp(-(d * d) / (2 * sigma * sigma)) * hover
            let f = min(1, max(0, 0.5 + d / (base + spacing)))
            let share = switch settings.alignment {
            case .start: max(0, 2 * f - 1)
            case .center: f
            case .end: min(1, 2 * f)
            }
            let leading = amount * share
            before += leading
            after += amount - leading
            return (leading, amount - leading)
        }
        let leading = max(0, origin + inset)
        let trailing = max(0, length - origin - total + inset)
        let leadingScale = before > leading ? leading / before : 1
        let trailingScale = after > trailing ? trailing / after : 1
        var x = origin + hPad - before * leadingScale
        return items.indices.map { i in
            x += pinGap(before: items[i], at: i)
            let size = width(of: items[i]) + growth[i].before * leadingScale + growth[i].after * trailingScale
            let center = x + size / 2
            x += size + spacing
            return (center, size)
        }
    }
}
