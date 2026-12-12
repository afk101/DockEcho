import SwiftUI

/// No probe at startup. Resolve only a running system Music process, once per user command.
actor ToolMusic {
    struct Target {
        let bundleID: String?
        let path: String?
        let pid: pid_t
    }

    static let system = ToolMusic(lookup: { identifier in
        NSRunningApplication.runningApplications(withBundleIdentifier: identifier).compactMap {
            guard !$0.isTerminated else { return nil }
            return Target(bundleID: $0.bundleIdentifier, path: $0.bundleURL?.path, pid: $0.processIdentifier)
        }
    }, send: { event in
        try event.sendEvent(options: [.waitForReply, .canInteract], timeout: MusicConstants.timeout)
    })

    private let lookup: (String) -> [Target]
    private let send: (NSAppleEventDescriptor) throws -> NSAppleEventDescriptor

    init(lookup: @escaping (String) -> [Target],
         send: @escaping (NSAppleEventDescriptor) throws -> NSAppleEventDescriptor) {
        self.lookup = lookup
        self.send = send
    }

    /// A synchronous Apple event may wait for permission. Keep it off the UI actor, without retries.
    func perform(_ command: MusicCommand) -> String? {
        guard !Task.isCancelled else { return nil }
        guard let target = lookup(MusicConstants.identifier).first(where: {
            $0.bundleID == MusicConstants.identifier && $0.path == MusicConstants.path && $0.pid > 0
        }) else { return MusicConstants.notRunning }
        let event = NSAppleEventDescriptor(eventClass: MusicConstants.eventClass, eventID: command.rawValue,
                                           targetDescriptor: .init(processIdentifier: target.pid),
                                           returnID: AEReturnID(kAutoGenerateReturnID),
                                           transactionID: AETransactionID(kAnyTransactionID))
        guard !Task.isCancelled else { return nil }
        do {
            let reply = try send(event)
            let code = reply.paramDescriptor(forKeyword: AEKeyword(keyErrorNumber))?.int32Value ?? 0
            return Self.feedback(Int(code))
        } catch {
            return Self.feedback((error as NSError).code)
        }
    }

    private static func feedback(_ code: Int) -> String? {
        switch code {
        case 0: return nil
        case errAEEventNotPermitted, errAEEventWouldRequireUserConsent: return MusicConstants.permission
        case procNotFound: return MusicConstants.notRunning
        case errAETimeout: return "“音乐”未及时响应，请先确认播放状态。"
        default: return "未能控制“音乐”。请确认有可播放的曲目后重试。"
        }
    }
}

private extension MusicCommand {
    var label: (title: String, icon: String) {
        switch self {
        case .previous: return ("上一首", "backward.end.fill")
        case .play: return ("播放", "play.fill")
        case .pause: return ("暂停", "pause.fill")
        case .next: return ("下一首", "forward.end.fill")
        }
    }
}

struct MusicCard: View {
    var player: ToolMusic = .system
    @State private var operation: Task<Void, Never>?
    @State private var message: String?

    var body: some View {
        SettingsGroup("音乐") {
            VStack(alignment: .leading, spacing: SettingsWindowLayout.iconGap) {
                HStack {
                    ForEach(MusicCommand.allCases, id: \.self) { command in
                        Button { perform(command) } label: {
                            Image(systemName: command.label.icon)
                                .frame(maxWidth: .infinity, minHeight: MusicConstants.controlHeight)
                                .contentShape(Rectangle())
                        }
                        .help(command.label.title)
                        .accessibilityLabel(command.label.title)
                        .disabled(operation != nil)
                    }
                }
                if let message {
                    Text(message).fixedSize(horizontal: false, vertical: true)
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, SettingsWindowLayout.rowSpacing)
        }
        .onDisappear {
            operation?.cancel()
            operation = nil
        }
    }

    private func perform(_ command: MusicCommand) {
        guard operation == nil else { return }
        message = nil
        operation = Task {
            let result = await player.perform(command)
            guard !Task.isCancelled else { return }
            message = result
            operation = nil
        }
    }
}
