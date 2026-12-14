import AppKit

/// 副本和小样共用的一次停留。命中同一格时，指针移动或放大重绘都不重启计时。
@MainActor
final class HoverNameDwell {
    private var candidate: Int?
    private var pending: DispatchWorkItem?
    var ready: Int? { pending == nil ? candidate : nil }

    func cancel() {
        pending?.cancel()
        pending = nil
        candidate = nil
    }

    func move(to index: Int?, mode: HoverNameMode, visible: Bool, onReady: @escaping () -> Void) {
        let next = mode == .off ? nil : index
        guard next != candidate else { return }
        let neighbor = if let candidate, let next { visible && abs(next - candidate) == 1 } else { false }
        cancel()
        candidate = next
        guard let next, mode == .delayed, !neighbor else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.candidate == next else { return }
            self.pending = nil
            onReady()
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + HoverNameMode.delay, execute: work)
    }
}

extension DockOrientation {
    /// 只移动名称，不扩大图标命中区。可用区放不下完整的一行时，不露出半个气泡。
    func hoverNameFrame(for icon: NSRect, size: NSSize, in area: NSRect) -> NSRect? {
        typealias Style = HoverNameStyle
        let safe = area.insetBy(dx: Style.margin, dy: Style.margin)
        guard !safe.isEmpty, safe.height >= size.height else { return nil }
        var left = safe.minX, right = safe.maxX
        var y = min(max(safe.minY, icon.midY - size.height / 2), safe.maxY - size.height)
        switch self {
        case .bottom:
            y = max(safe.minY, icon.maxY + Style.bottomGap)
            guard y + size.height <= safe.maxY else { return nil }
        case .left: left = max(left, icon.maxX + Style.sideGap)
        case .right: right = min(right, icon.minX - Style.sideGap)
        }
        let width = min(size.width, floor(right - left))
        guard width >= min(size.width, Style.truncatedWidth) else { return nil }
        let x = min(max(left, icon.midX - width / 2), right - width)
        return NSRect(x: x, y: y, width: width, height: size.height)
    }
}
