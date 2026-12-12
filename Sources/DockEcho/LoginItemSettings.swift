import ServiceManagement
import SwiftUI

@MainActor
struct LoginItemService {
    enum Status {
        case disabled, enabled, requiresApproval, unavailable, legacy
    }

    let status: () -> Status
    let setEnabled: (Bool) throws -> Void
    let openSettings: () -> Bool

    static var system: Self {
        guard #available(macOS 13, *) else {
            return legacy { NSWorkspace.shared.open($0) }
        }

        let app = SMAppService.mainApp
        return Self(status: {
            switch app.status {
            case .enabled: return .enabled
            case .notRegistered: return .disabled
            case .requiresApproval: return .requiresApproval
            case .notFound: return .unavailable
            @unknown default: return .unavailable
            }
        }, setEnabled: { enabled in
            if enabled { try app.register() } else { try app.unregister() }
        }, openSettings: {
            SMAppService.openSystemSettingsLoginItems()
            return true
        })
    }

    static func legacy(open: @escaping (URL) -> Bool) -> Self {
        Self(status: { .legacy }, setEnabled: { _ in }, openSettings: {
            open(LoginItemConstants.legacyURL) || open(LoginItemConstants.usersPane)
        })
    }
}

/// ServiceManagement persists this choice. Never replace the actual status with a local switch value.
@MainActor
final class LoginItemSettings: ObservableObject {
    private let service: LoginItemService
    @Published private(set) var status: LoginItemService.Status
    @Published private(set) var error: String?

    init(service: LoginItemService) {
        self.service = service
        status = service.status()
    }

    func refresh() {
        status = service.status()
        error = nil
    }

    func setEnabled(_ enabled: Bool) {
        refresh()
        let canChange = enabled ? status == .disabled : status == .enabled || status == .requiresApproval
        guard canChange else { return }

        // A denied registration can throw and still leave a pending approval.
        try? service.setEnabled(enabled)
        refresh()
        if status == (enabled ? .enabled : .disabled) || (enabled && status == .requiresApproval) { return }
        error = "未能\(enabled ? "开启" : "关闭")登录时启动。请检查系统登录项。"
    }

    func openSettings() {
        error = service.openSettings() ? nil : "无法打开设置。请在“用户与群组”中选择“登录项”。"
    }
}

@MainActor
struct LoginItemSettingsGroup: View {
    @ObservedObject var login: LoginItemSettings

    var body: some View {
        SettingsGroup("启动") {
            switch login.status {
            case .enabled, .disabled:
                SettingsToggle("登录时启动 DockEcho", detail: login.error,
                               isOn: Binding(get: { login.status == .enabled }, set: login.setEnabled))
            case .requiresApproval:
                SettingsRow("登录时启动尚未生效", detail: login.error ?? "请在系统设置的登录项中允许 DockEcho。") {
                    settingsButton
                }
                Divider()
                SettingsRow("不再申请登录时启动") {
                    Button("撤销申请") { login.setEnabled(false) }
                }
            case .legacy:
                SettingsRow("登录时启动 DockEcho", detail: login.error ?? "在“用户与群组”的登录项中添加或移除 DockEcho。") {
                    settingsButton
                }
            case .unavailable:
                SettingsRow("无法读取登录项", detail: "请检查 DockEcho 是否已正确安装。") {
                    settingsButton
                }
            }
            if login.error != nil && (login.status == .disabled || login.status == .enabled) {
                Divider()
                SettingsRow("管理登录项") { settingsButton }
            }
        }
        .onAppear(perform: login.refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            login.refresh()
        }
    }

    private var settingsButton: some View {
        Button("打开登录项…", action: login.openSettings)
    }
}
