import CoreAudio
import Foundation

/// Only the output route is writable. Neither the input nor the alert-sound route is a choice here.
protocol AudioOutputHAL {
    func deviceIDs() throws -> [AudioDeviceID]
    func value(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> UInt32?
    func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String?
    func hasOutputChannels(_ id: AudioDeviceID) -> Bool
    func setDefaultOutput(_ id: AudioDeviceID) throws
    @MainActor func observe(_ changed: @escaping @MainActor (AudioObjectPropertySelector) -> Void) -> (() -> Void)?
}

struct AudioOutput: Identifiable, Equatable {
    /// The UID identifies a device, the object ID this connection. Never rebind a stale row by name.
    struct ID: Hashable {
        let uid: String
        let object: AudioDeviceID
    }

    let id: ID
    let name: String
    let transport: UInt32
}

struct AudioOutputs: Equatable {
    let devices: [AudioOutput]
    let current: AudioOutput.ID?

    init(_ candidates: [AudioOutput], current: AudioDeviceID) {
        let byUID = Dictionary(grouping: candidates, by: \.id.uid)
        devices = candidates.filter { byUID[$0.id.uid]?.count == 1 }.sorted {
            $0.name == $1.name ? $0.id.uid < $1.id.uid : $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        self.current = devices.first { $0.id.object == current }?.id
    }
}

enum AudioOutputError: Error {
    case unreadable, unavailable, denied
}

/// HAL property reads can block. Serialize the preflight and the single write away from the UI.
actor AudioOutputRoute {
    private let hal: AudioOutputHAL

    init(_ hal: AudioOutputHAL) { self.hal = hal }

    func read() throws -> AudioOutputs {
        try Task.checkCancellation()
        let ids = try hal.deviceIDs()
        let devices = try ids.compactMap { object -> AudioOutput? in
            try Task.checkCancellation()
            guard let id = available(object) else { return nil }
            try Task.checkCancellation()
            let name = hal.string(object, kAudioObjectPropertyName)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let transport = hal.value(object, kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal)
            return AudioOutput(id: id, name: name.flatMap { $0.isEmpty ? nil : $0 } ?? "未命名设备",
                               transport: transport ?? kAudioDeviceTransportTypeUnknown)
        }
        try Task.checkCancellation()
        return AudioOutputs(devices, current: try defaultID())
    }

    /// A successful setter only acknowledges submission. The panel still needs a notification and readback.
    func submit(_ id: AudioOutput.ID) throws -> Bool {
        try Task.checkCancellation()
        let latest = try read()
        guard latest.devices.contains(where: { $0.id == id }) else { throw AudioOutputError.unavailable }
        guard latest.current != id else { return false }
        try Task.checkCancellation()
        guard available(id.object) == id else { throw AudioOutputError.unavailable }
        try Task.checkCancellation()
        try hal.setDefaultOutput(id.object)
        return true
    }

    private func defaultID() throws -> AudioDeviceID {
        guard let id = hal.value(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice,
                                 kAudioObjectPropertyScopeGlobal) else { throw AudioOutputError.unreadable }
        return id
    }

    private func available(_ object: AudioDeviceID) -> AudioOutput.ID? {
        guard object != kAudioObjectUnknown,
              hal.value(object, kAudioDevicePropertyDeviceIsAlive, kAudioObjectPropertyScopeGlobal) == 1,
              hal.value(object, kAudioDevicePropertyDeviceCanBeDefaultDevice, kAudioObjectPropertyScopeOutput) == 1,
              hal.hasOutputChannels(object), let uid = hal.string(object, kAudioDevicePropertyDeviceUID),
              !uid.isEmpty else { return nil }
        return AudioOutput.ID(uid: uid, object: object)
    }
}
