import CoreAudio
import Foundation

struct CoreAudioOutput: AudioOutputHAL {
    private let system = AudioObjectID(kAudioObjectSystemObject)

    private func address(_ selector: AudioObjectPropertySelector,
                         _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    func deviceIDs() throws -> [AudioDeviceID] {
        var property = address(kAudioHardwarePropertyDevices)
        var bytes: UInt32 = 0
        let stride = MemoryLayout<AudioDeviceID>.stride
        guard AudioObjectGetPropertyDataSize(system, &property, 0, nil, &bytes) == noErr,
              Int(bytes).isMultiple(of: stride) else { throw AudioOutputError.unreadable }
        if bytes == 0 { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(bytes) / stride)
        let status = ids.withUnsafeMutableBytes {
            AudioObjectGetPropertyData(system, &property, 0, nil, &bytes, $0.baseAddress!)
        }
        guard status == noErr, Int(bytes).isMultiple(of: stride),
              Int(bytes) / stride <= ids.count else { throw AudioOutputError.unreadable }
        return Array(ids.prefix(Int(bytes) / stride))
    }

    func value(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> UInt32? {
        var property = address(selector, scope)
        var result: UInt32 = 0
        var size = UInt32(MemoryLayout.size(ofValue: result))
        guard AudioObjectGetPropertyData(id, &property, 0, nil, &size, &result) == noErr,
              size == MemoryLayout.size(ofValue: result) else { return nil }
        return result
    }

    func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var property = address(selector)
        var result: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout.size(ofValue: result))
        guard AudioObjectGetPropertyData(id, &property, 0, nil, &size, &result) == noErr else { return nil }
        // AudioHardwareBase.h transfers ownership of both the UID and the human-readable name.
        return result?.takeRetainedValue() as String?
    }

    func hasOutputChannels(_ id: AudioDeviceID) -> Bool {
        var property = address(kAudioDevicePropertyStreamConfiguration, kAudioObjectPropertyScopeOutput)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &property, 0, nil, &size) == noErr,
              size >= MemoryLayout<AudioBufferList>.size else { return false }
        let capacity = Int(size)
        let storage = UnsafeMutableRawPointer.allocate(byteCount: capacity, alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { storage.deallocate() }
        guard AudioObjectGetPropertyData(id, &property, 0, nil, &size, storage) == noErr,
              size <= capacity, size >= MemoryLayout<AudioBufferList>.size else { return false }
        let list = storage.assumingMemoryBound(to: AudioBufferList.self)
        // Do not walk beyond a shorter result if a virtual device reconfigured while we were reading it.
        let buffers = 1 + (Int(size) - MemoryLayout<AudioBufferList>.size) / MemoryLayout<AudioBuffer>.stride
        guard list.pointee.mNumberBuffers <= buffers else { return false }
        return UnsafeMutableAudioBufferListPointer(list).contains { $0.mNumberChannels > 0 }
    }

    func setDefaultOutput(_ id: AudioDeviceID) throws {
        var property = address(kAudioHardwarePropertyDefaultOutputDevice)
        var writable: DarwinBoolean = false
        guard AudioObjectIsPropertySettable(system, &property, &writable) == noErr,
              writable.boolValue else { throw AudioOutputError.denied }
        var target = id
        let size = UInt32(MemoryLayout.size(ofValue: target))
        try Task.checkCancellation()
        guard AudioObjectSetPropertyData(system, &property, 0, nil, size, &target) == noErr else {
            throw AudioOutputError.denied
        }
    }

    @MainActor
    func observe(_ changed: @escaping @MainActor (AudioObjectPropertySelector) -> Void) -> (() -> Void)? {
        var cleanups: [() -> Void] = []
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice] {
            var property = address(selector)
            let listener: AudioObjectPropertyListenerBlock = { _, _ in
                Task { @MainActor in changed(selector) }
            }
            guard AudioObjectAddPropertyListenerBlock(system, &property, .main, listener) == noErr else {
                cleanups.forEach { $0() }
                return nil
            }
            cleanups.append {
                AudioObjectRemovePropertyListenerBlock(system, &property, .main, listener)
            }
        }
        return { cleanups.forEach { $0() } }
    }
}
