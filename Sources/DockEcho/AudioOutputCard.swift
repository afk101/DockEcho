import CoreAudio
import SwiftUI

struct AudioOutputCard: View {
    @ObservedObject var model: ToolAudioOutput
    let session: UUID

    var body: some View {
        SettingsGroup("声音输出") {
            if let outputs = model.outputs {
                ForEach(outputs.devices) { device in
                    row(device, in: outputs)
                    Divider()
                }
            }
            HStack(spacing: SettingsWindowLayout.iconGap) {
                Text(message)
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                SettingsButton(title: "刷新", label: "刷新声音输出") { model.reload(session) }
                    .fixedSize()
                    .disabled(model.feedback == .reading || model.feedback == .switching)
            }
            .padding(.vertical, SettingsWindowLayout.rowSpacing)
        }
    }

    private func row(_ device: AudioOutput, in outputs: AudioOutputs) -> some View {
        let id = device.id
        let detail = outputs.detail(for: device)
        return HStack(spacing: SettingsWindowLayout.iconGap) {
            Image(systemName: device.icon).foregroundStyle(.secondary)
                .frame(width: SettingsWindowLayout.iconSize).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: SettingsWindowLayout.labelGap) {
                Text(verbatim: device.name).lineLimit(2).truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: true)
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(device.name)
            if outputs.current == id {
                Label {
                    Text("当前")
                } icon: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor)
                }.fixedSize()
            } else {
                SettingsButton(title: "切换") { model.choose(id, in: session) }
                    .fixedSize()
                    .accessibilityLabel("切换到\(device.name)，\(detail)")
                    .disabled(model.feedback == .switching || model.feedback == .reading)
            }
        }
        .padding(.vertical, SettingsWindowLayout.rowSpacing)
    }

    private var message: String {
        switch model.feedback {
        case .reading: return "正在读取声音输出…"
        case .switching: return "正在确认系统默认输出…"
        case .switched: return "已切换系统默认输出。"
        case .alreadyCurrent: return "所选设备已是当前输出。"
        case .unavailable: return "设备已不可用，请重新选择。"
        case .denied: return "系统拒绝切换，请检查声音设置。"
        case .unconfirmed: return "未能确认切换，请核对当前输出。"
        case .unreadable: return "无法读取声音输出，请刷新。"
        case .noListener: return "无法跟踪设备变化，请刷新。"
        case .idle:
            guard let outputs = model.outputs, !outputs.devices.isEmpty else { return "没有可用的声音输出设备。" }
            return outputs.current == nil ? "未能识别当前输出。" : "切换会更改系统默认输出。"
        }
    }
}

extension AudioOutputs {
    /// The visible ordinal follows UID order, not the order in which HAL happened to return the ports.
    func detail(for device: AudioOutput) -> String {
        let peers = devices.filter { $0.name == device.name }
        guard peers.count > 1, let index = peers.firstIndex(of: device) else { return device.connection }
        return "\(device.connection) · \(index + 1) 号"
    }
}

private extension AudioOutput {
    var connection: String {
        switch transport {
        case kAudioDeviceTransportTypeBuiltIn: return "内置"
        case kAudioDeviceTransportTypeUSB: return "USB"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return "蓝牙"
        case kAudioDeviceTransportTypeHDMI: return "HDMI"
        case kAudioDeviceTransportTypeDisplayPort: return "DisplayPort"
        case kAudioDeviceTransportTypeAirPlay: return "AirPlay"
        case kAudioDeviceTransportTypeVirtual: return "虚拟设备"
        case kAudioDeviceTransportTypeAggregate: return "聚合设备"
        default: return "声音输出设备"
        }
    }

    var icon: String {
        switch transport {
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: return "display"
        case kAudioDeviceTransportTypeAirPlay: return "airplayaudio"
        case kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate: return "waveform"
        default: return "speaker.wave.2"
        }
    }
}
