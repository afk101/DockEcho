import AppKit

/// 只从按键时的原窗确定来源。屏幕按 Quartz 左边缘、上边缘排序，不依赖系统枚举顺序。
struct FocusedWindowMove: Equatable {
    let source: MoveDisplay
    let destination: MoveDisplay
    let before: CGRect
    let goal: CGRect

    init?(before: CGRect, displays: [MoveDisplay], reservations: [DockReservation],
          target: FocusedWindowTarget, pointer: CGDirectDisplayID?, shrink: Bool) {
        guard displays.count > 1, let height = displays.first?.frame.height, !before.isEmpty,
              displays.allSatisfy({ $0.id != 0 && !$0.key.isEmpty && $0.current(in: displays) != nil }),
              let origin = displays.first(where: { $0.frame.contains(before) }) else { return nil }
        let ordered = displays.sorted {
            if $0.frame.minX == $1.frame.minX { return $0.frame.minY < $1.frame.minY }
            return $0.frame.minX < $1.frame.minX
        }
        for (index, screen) in ordered.enumerated() {
            guard !ordered.prefix(index).contains(where: { $0.frame.intersects(screen.frame) }) else { return nil }
        }
        let next: MoveDisplay
        switch target {
        case .next:
            guard let index = ordered.firstIndex(of: origin) else { return nil }
            next = ordered[(index + 1) % ordered.count]
        case .pointer:
            guard let display = displays.first(where: { $0.id == pointer }), display != origin else { return nil }
            next = display
        }
        func usable(_ display: MoveDisplay) -> CGRect? {
            WindowPairArea(display: display, reservations: reservations, primaryHeight: height)?.usable
        }
        guard let from = usable(origin), from.contains(before), let to = usable(next) else { return nil }
        var frame = WindowLayout.movedFrame(before, from: from, to: to)
        frame.origin = CGPoint(x: frame.minX.rounded(), y: frame.minY.rounded())
        guard (shrink || frame.size == before.size), to.contains(frame) else { return nil }
        self.source = origin
        self.destination = next
        self.before = before
        goal = frame
    }
}
