import CoreAudio
import XCTest
@testable import DockEcho

/// All writable tests use this in-memory HAL. Only explicit test notifications reach the panel.
final class OutputReceiver: AudioOutputHAL {
    struct Port {
        let object: AudioDeviceID
        var uid: String
        var name = "录音室"
        var alive = true
        var eligible = true
        var channels = true
        var transport = kAudioDeviceTransportTypeUSB
    }
    struct State {
        var ports = [Port(object: 41, uid: "usb.B"), Port(object: 42, uid: "usb.A")]
        var current: AudioDeviceID? = 41
        var reads = 0
        var writes = [AudioDeviceID]()
        var namesRead = Set<AudioDeviceID>()
        var reject = false
        var apply = true
        var beforeCurrent: (() -> Void)?
    }
    private let lock = NSLock()
    private var data = State()
    var state: State { lock.withLock { data } }
    func edit(_ update: (inout State) -> Void) { lock.withLock { update(&data) } }

    func deviceIDs() -> [AudioDeviceID] {
        edit { $0.reads += 1 }
        return state.ports.map(\.object)
    }

    func value(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> UInt32? {
        if selector == kAudioHardwarePropertyDefaultOutputDevice {
            XCTAssertEqual(id, AudioObjectID(kAudioObjectSystemObject))
            XCTAssertEqual(scope, kAudioObjectPropertyScopeGlobal)
            let captured = state
            captured.beforeCurrent?()
            return captured.current
        }
        guard let port = state.ports.first(where: { $0.object == id }) else { return nil }
        switch selector {
        case kAudioDevicePropertyDeviceCanBeDefaultDevice:
            XCTAssertEqual(scope, kAudioObjectPropertyScopeOutput)
            return port.eligible ? 1 : 0
        case kAudioDevicePropertyDeviceIsAlive: return port.alive ? 1 : 0
        case kAudioDevicePropertyTransportType: return port.transport
        default: XCTFail("Unexpected property: \(selector)"); return nil
        }
    }

    func hasOutputChannels(_ id: AudioDeviceID) -> Bool {
        state.ports.first { $0.object == id }?.channels == true
    }

    func string(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> String? {
        guard let port = state.ports.first(where: { $0.object == id }) else { return nil }
        if selector == kAudioDevicePropertyDeviceUID { return port.uid }
        XCTAssertEqual(selector, kAudioObjectPropertyName)
        edit { $0.namesRead.insert(id) }
        return port.name
    }

    func setDefaultOutput(_ id: AudioDeviceID) throws {
        try lock.withLock {
            data.writes.append(id)
            if data.reject { throw AudioOutputError.denied }
            if data.apply { data.current = id }
        }
    }

    @MainActor var listener: (@MainActor (AudioObjectPropertySelector) -> Void)?
    @MainActor var removals = 0
    @MainActor var refuseObserver = false
    @MainActor func observe(_ changed: @escaping @MainActor (AudioObjectPropertySelector) -> Void) -> (() -> Void)? {
        XCTAssertNil(listener)
        guard !refuseObserver else { return nil }
        listener = changed
        return { self.removals += 1; self.listener = nil }
    }
}

final class AudioOutputRouteTests: XCTestCase {
    func testOnlyUsableOutputsExposeNamesAndSameNamesKeepTheirOwnIdentity() async throws {
        let hal = OutputReceiver()
        hal.edit {
            $0.ports += [.init(object: 43, uid: "input", channels: false),
                         .init(object: 44, uid: "offline", alive: false),
                         .init(object: 45, uid: "ineligible", eligible: false),
                         .init(object: 46, uid: ""),
                         .init(object: 47, uid: "virtual", name: "虚拟混音", transport: kAudioDeviceTransportTypeVirtual)]
        }
        let route = AudioOutputRoute(hal)
        let first = try await route.read()
        XCTAssertEqual(hal.state.namesRead, [41, 42, 47])
        XCTAssertEqual(first.devices.count, 3)
        XCTAssertEqual(first.devices.filter { $0.name == "录音室" }.map(\.id.object), [42, 41])
        XCTAssertEqual(first.current?.uid, "usb.B")
        XCTAssertEqual(first.devices.first { $0.id.object == 47 }?.transport, kAudioDeviceTransportTypeVirtual)
        hal.edit { $0.ports.reverse() }
        let reordered = try await route.read()
        XCTAssertEqual(first, reordered)
        let noOp = try await route.submit(XCTUnwrap(first.current))
        XCTAssertFalse(noOp)
        XCTAssertTrue(hal.state.writes.isEmpty)
    }

    func testHotUnplugIDReuseAndDuplicateUIDFailClosed() async throws {
        let hal = OutputReceiver()
        let route = AudioOutputRoute(hal)
        let initial = try await route.read()
        let target = try XCTUnwrap(initial.devices.first { $0.id.object == 42 }?.id)
        for replacement in [[], [.init(object: 42, uid: "new")], [.init(object: 99, uid: target.uid)],
                            [.init(object: 42, uid: target.uid, alive: false)],
                            [.init(object: 42, uid: target.uid), .init(object: 99, uid: target.uid)]] as [[OutputReceiver.Port]] {
            hal.edit { $0.ports = replacement }
            do {
                _ = try await route.submit(target)
                XCTFail("A stale choice must not be sent")
            } catch AudioOutputError.unavailable {}
        }
        XCTAssertTrue(hal.state.writes.isEmpty)
    }

    func testRechecksTheConnectionBetweenListingAndSubmission() async throws {
        let hal = OutputReceiver()
        let route = AudioOutputRoute(hal)
        let initial = try await route.read()
        let target = try XCTUnwrap(initial.devices.first { $0.id.object == 42 }?.id)
        hal.edit { state in
            state.beforeCurrent = { [weak hal] in hal?.edit { $0.ports[1].uid = "replacement" } }
        }
        do {
            _ = try await route.submit(target)
            XCTFail("Object ID was reused")
        } catch AudioOutputError.unavailable {}
        XCTAssertTrue(hal.state.writes.isEmpty)
    }

    func testUnknownIsNotTheFirstRowAndReadFailuresNeverWrite() async throws {
        let hal = OutputReceiver()
        let route = AudioOutputRoute(hal)
        hal.edit { $0.current = kAudioObjectUnknown }
        let initial = try await route.read()
        XCTAssertNil(initial.current)
        hal.edit { $0.current = nil }
        do {
            _ = try await route.submit(XCTUnwrap(initial.devices.first?.id))
            XCTFail("Unable to read current output")
        } catch AudioOutputError.unreadable {}
        XCTAssertTrue(hal.state.writes.isEmpty)
    }
}
