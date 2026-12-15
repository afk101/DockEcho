import AppKit

/// 只在一次后台读取中保留窗口身份。不读标题、图像，不按应用名、焦点或窗口大小推定全屏。
struct NativeFullScreenWindow: Equatable {
    let pid: pid_t
    let id: CGWindowID
    let frame: CGRect

    init?(_ row: [String: Any]) {
        guard let pid = row[kCGWindowOwnerPID as String] as? pid_t, pid > 0, pid != getpid(),
              let id = row[kCGWindowNumber as String] as? CGWindowID, id != 0,
              row[kCGWindowLayer as String] as? Int == 0, row[kCGWindowIsOnscreen as String] as? Bool == true,
              let alpha = row[kCGWindowAlpha as String] as? Double, alpha > 0,
              let bounds = row[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds), !frame.isEmpty else { return nil }
        self.pid = pid
        self.id = id
        self.frame = frame
    }

    static func read(_ displays: [MoveDisplay]) -> Set<CGDirectDisplayID> {
        guard !displays.isEmpty, AXIsProcessTrusted(),
              let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                   kCGNullWindowID) as? [[String: Any]] else { return [] }
        return confirmed(in: rows, on: displays) { $0.isNative() }
    }

    static func confirmed(in rows: [[String: Any]], on displays: [MoveDisplay],
                          verify: (Self) -> Bool) -> Set<CGDirectDisplayID> {
        var result = Set<CGDirectDisplayID>()
        for row in rows {
            if Task.isCancelled || result.count == displays.count { break }
            guard let window = Self(row) else { continue }
            // 几何只缩小候选范围。允许顶部为摄像头留空，排除跨屏和单侧平铺。
            let matches = displays.filter { $0.frame.contains(window.frame) }
            guard matches.count == 1, let display = matches.first, !result.contains(display.id),
                  display.frame.width == window.frame.width, display.frame.maxY == window.frame.maxY,
                  verify(window) else { continue }
            result.insert(display.id)
        }
        return result
    }

    func matches(owner: pid_t, window: CGWindowID, bounds: CGRect?, minimized: Bool?, fullScreen: Bool?) -> Bool {
        owner == pid && window == id && bounds == frame && minimized == false && fullScreen == true
    }

    private func isNative() -> Bool {
        guard let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular,
              !app.isHidden, !app.isTerminated, let windows = AX.knownWindows(of: pid) else { return false }
        for element in windows {
            if Task.isCancelled { return false }
            var owner: pid_t = 0
            guard AXUIElementGetPid(element, &owner) == .success, owner == pid,
                  AXUIElementSetMessagingTimeout(element, WindowSearchDefaults.elementTimeout) == .success,
                  AX.windowID(element) == id else { continue }
            guard AX.string(element, kAXRoleAttribute) == kAXWindowRole,
                  AX.string(element, kAXSubroleAttribute) == kAXStandardWindowSubrole,
                  matches(owner: owner, window: AX.windowID(element), bounds: AX.frame(element),
                          minimized: AX.bool(element, kAXMinimizedAttribute), fullScreen: AX.bool(element, "AXFullScreen")),
                  !Task.isCancelled, !app.isTerminated, !app.isHidden else { return false }
            // AX 等待期间可能切换空间或移动窗口。只复核原编号，不拿同一进程的另一扇窗替代。
            let rows = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]]
            return rows?.count == 1 && rows?.first.flatMap(Self.init) == self
        }
        return false
    }
}
