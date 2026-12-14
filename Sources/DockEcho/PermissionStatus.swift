import AppKit
import Combine

/// Only for display. Never use these observations to authorize a feature.
struct PermissionSnapshot: Equatable {
    enum DockRead { case checking, succeeded, unavailable, unknown }
    enum Thumbnail { case unverified, succeeded, earlier }

    var accessibility: Bool?
    var recording: Bool?
    var dockRead: DockRead = .checking
    var thumbnail: Thumbnail = .unverified
    var protected = false

    func reported(_ permission: AssistantPermission) -> Bool? {
        permission == .accessibility ? accessibility : recording
    }

    func report(_ permission: AssistantPermission) -> String {
        guard let allowed = reported(permission) else { return "等待系统报告" }
        return allowed ? "系统报告已允许" : "系统未确认允许"
    }

    /// A checkmark needs both the system report and a current observation.
    func confirmed(_ permission: AssistantPermission) -> Bool {
        guard !protected, reported(permission) == true else { return false }
        return permission == .accessibility ? dockRead == .succeeded : thumbnail == .succeeded
    }

    func result(_ permission: AssistantPermission) -> String {
        if protected { return "演示保护中，仅查看系统报告" }
        switch permission {
        case .accessibility:
            switch dockRead {
            case .checking: return "正在检查程序坞…"
            case .succeeded: return "已成功读取程序坞"
            case .unavailable: return "无法读取程序坞"
            case .unknown: return "读取结果未知（可能超时）"
            }
        case .screenRecording:
            switch thumbnail {
            case .unverified: return "尚未验证缩略图"
            case .succeeded: return "最近一次缩略图生成成功"
            case .earlier: return "本次运行曾生成缩略图，当前未验证"
            }
        }
    }

    func guidance(_ permission: AssistantPermission) -> String {
        permission.impact + nextStep(permission)
    }

    private func nextStep(_ permission: AssistantPermission) -> String {
        if protected { return "共享结束后再检查。" }
        if permission == .accessibility {
            if dockRead == .checking { return "请稍候。" }
            if dockRead == .unknown { return "请稍后重新检查。" }
            if dockRead == .unavailable { return "请在系统设置中核对权限。" }
        }
        if reported(permission) != true { return "请在系统设置中核对权限。" }
        if permission == .screenRecording && thumbnail != .succeeded {
            return "可悬停查看预览；若系统提示，请重新打开应用。"
        }
        return "无需操作。"
    }
}

/// The only paths from the permission UI to a prompt or to System Settings.
struct PermissionActions {
    var accessibilityAvailable = { Permissions.accessibility }
    var requestAccessibility = Permissions.requestAccessibility
    var requestRecording = Permissions.requestScreenRecording
    var open: (AssistantPermission) -> Void = {
        switch $0 {
        case .accessibility: Permissions.openAccessibilitySettings()
        case .screenRecording: Permissions.openScreenRecordingSettings()
        }
    }
}

@MainActor
final class PermissionStatus: ObservableObject {
    typealias Probe = (@escaping (Bool?) -> Void) -> Void
    typealias Reports = (_ includeScreen: Bool) -> (accessibility: Bool, recording: Bool?)
    @Published private(set) var snapshot = PermissionSnapshot()
    let actions: PermissionActions

    private let privacy: PreviewPrivacy
    private let reports: Reports
    private let probe: Probe
    private var pending: PresentationRequest?
    private var lastCheck: TimeInterval?
    private var observers = Set<AnyCancellable>()

    init(privacy: PreviewPrivacy, notifications: NotificationCenter = .default,
         reports: @escaping Reports = { includeScreen in
             (Permissions.accessibilityReported, includeScreen ? Permissions.screenRecordingReported : nil)
         },
         probe: @escaping Probe = { reply in
             DispatchQueue.global(qos: .userInitiated).async {
                 // The runtime probe already limits AX messaging to half a second.
                 let value = UserDefaults.standard.presentationProtected ? nil : Permissions.probeAccessibility()
                 DispatchQueue.main.async { reply(value) }
             }
         }, actions: PermissionActions = PermissionActions()) {
        self.privacy = privacy
        self.reports = reports
        self.probe = probe
        self.actions = actions
        privacy.presentationChanged.sink { [weak self] _ in self?.invalidate() }.store(in: &observers)
        notifications.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in self?.invalidate() }.store(in: &observers)
    }

    private func invalidate() {
        guard lastCheck != nil || snapshot.thumbnail == .succeeded else { return }
        refresh(recheck: true, includeScreen: snapshot.recording != nil)
    }

    /// Coalesce adjacent appearances. A manual recheck, foreground return or privacy
    /// transition always supersedes the pending read, even if the reports did not change.
    func refresh(recheck: Bool = false, includeScreen: Bool = true) {
        let now = ProcessInfo.processInfo.systemUptime
        let report = reports(includeScreen)
        let recording = report.recording ?? snapshot.recording
        let protected = privacy.presentationProtected
        if !recheck, let lastCheck, now - lastCheck < PermissionStatusText.coalescingInterval,
           snapshot.accessibility == report.accessibility, snapshot.recording == recording,
           snapshot.protected == protected { return }
        lastCheck = now
        pending = nil
        var thumbnail = snapshot.thumbnail
        if thumbnail == .succeeded, recheck || protected || recording != true || snapshot.recording == false {
            thumbnail = .earlier
        }
        snapshot = PermissionSnapshot(accessibility: report.accessibility, recording: recording,
                                      dockRead: protected ? .unknown : .checking, thumbnail: thumbnail, protected: protected)
        guard !protected else { return }
        let request = privacy.presentationRequest()
        guard request.isCurrent else { snapshot.dockRead = .unknown; return }
        pending = request
        let finish: (Bool?) -> Void = { [weak self] value in
            guard let self, self.pending === request, request.isCurrent else { return }
            self.pending = nil
            self.snapshot.dockRead = value.map { $0 ? .succeeded : .unavailable } ?? .unknown
        }
        probe(finish)
        if pending === request {
            // Also handle an unresponsive receiver. Ignore any response after this deadline.
            DispatchQueue.main.asyncAfter(deadline: .now() + PermissionStatusText.probeDeadline) { finish(nil) }
        }
    }

    /// A real preview delivered an image. Neither identity nor image leaves its normal path.
    func thumbnailSucceeded() {
        guard !privacy.presentationProtected, snapshot.thumbnail != .succeeded else { return }
        snapshot.thumbnail = .succeeded
    }
}
