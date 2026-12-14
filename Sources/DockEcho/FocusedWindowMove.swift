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

extension FocusedWindowMove {
    /// 只在串行移窗队列执行。每次写入前后都核验同一焦点，不能改选同名窗口。
    func apply(_ window: PairWindow, using access: WindowPairAccess, allowed: () -> Bool) -> WindowTransfer? {
        let element = window.target.element
        let shrink = before.size != goal.size
        let intermediate = CGRect(origin: before.origin, size: goal.size)
        func matches(_ frame: CGRect, resizing: Bool) -> Bool {
            allowed() && access.read(window, requiresResize: resizing) == frame &&
                access.hasFocus(window) && allowed()
        }
        func failed() -> WindowTransfer? {
            // 只能恢复本次缩小的精确中间帧，系统限制或手动调整后的未知帧不再写入。
            if shrink && matches(intermediate, resizing: true) {
                _ = access.windows.size(element, before.size)
                _ = matches(before, resizing: false)
            }
            return nil
        }

        guard matches(before, resizing: shrink) else { return nil }
        if shrink {
            guard access.windows.size(element, goal.size),
                  matches(intermediate, resizing: false) else { return failed() }
        }
        let accepted = access.windows.position(element, goal.origin)
        guard allowed(), let actual = access.read(window, requiresResize: false),
              accepted, actual == goal, access.hasFocus(window), allowed() else { return failed() }
        return WindowTransfer(target: window.target, before: before, after: actual,
                              destination: destination, displays: [source, destination])
    }
}
