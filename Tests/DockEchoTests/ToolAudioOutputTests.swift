import CoreAudio
import XCTest
@testable import DockEcho

@MainActor
func awaitOutput(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) {
    let end = Date().addingTimeInterval(4)
    while !condition(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    XCTAssertTrue(condition(), file: file, line: line)
}

@MainActor
final class ToolAudioOutputTests: XCTestCase {
    private let receiver = OutputReceiver()
    private lazy var panel = ToolAudioOutput(receiver)

    private func open() throws -> (UUID, AudioOutput.ID) {
        panel.start()
        awaitOutput { self.panel.outputs != nil }
        let target = try XCTUnwrap(panel.outputs?.devices.first { $0.id.object == 42 })
        return (try XCTUnwrap(panel.session), target.id)
    }

    func testSingleExplicitWriteNeedsDefaultNotificationAndMatchingReadback() throws {
        let (key, id) = try open()
        defer { panel.stop() }
        XCTAssertTrue(receiver.state.writes.isEmpty)
        receiver.edit { $0.apply = false }
        panel.choose(id, in: key)
        panel.choose(id, in: key)
        awaitOutput { self.receiver.state.reads >= 3 }
        receiver.listener?(kAudioHardwarePropertyDefaultOutputDevice)
        awaitOutput { self.receiver.state.reads >= 4 }
        XCTAssertEqual(panel.feedback, .switching, "A notification without matching readback is not success")
        receiver.edit { $0.current = id.object }
        receiver.listener?(kAudioHardwarePropertyDevices)
        awaitOutput { self.panel.feedback == .switched }
        XCTAssertEqual(panel.outputs?.current, id)
        receiver.edit { $0.current = 41 }
        receiver.listener?(kAudioHardwarePropertyDefaultOutputDevice)
        receiver.listener?(kAudioHardwarePropertyDevices)
        awaitOutput { self.panel.outputs?.current?.object == 41 }
        XCTAssertEqual(panel.feedback, .idle)
        XCTAssertEqual(receiver.state.writes, [42])
    }

    func testReadbackWithoutDefaultNotificationTimesOutAndDoesNotRetry() throws {
        let (key, id) = try open()
        defer { panel.stop() }
        panel.choose(id, in: key)
        awaitOutput { self.panel.outputs?.current == id }
        receiver.listener?(kAudioHardwarePropertyDevices)
        awaitOutput { self.panel.feedback == .unconfirmed }
        receiver.listener?(kAudioHardwarePropertyDefaultOutputDevice)
        awaitOutput { self.receiver.state.reads >= 5 }
        XCTAssertEqual(panel.feedback, .unconfirmed)
        XCTAssertEqual(receiver.state.writes, [42])
    }

    func testRefusalUnplugMissingCurrentAndObserverFailureAreNotSuccess() throws {
        receiver.refuseObserver = true
        panel.start()
        defer { panel.stop() }
        XCTAssertEqual(panel.feedback, .noListener)
        XCTAssertEqual(receiver.state.reads, 0)
        receiver.refuseObserver = false
        panel.reload(try XCTUnwrap(panel.session))
        let (key, id) = try open()
        receiver.edit { $0.reject = true }
        panel.choose(id, in: key)
        awaitOutput { self.panel.feedback == .denied }
        XCTAssertEqual(panel.outputs?.current?.object, 41)
        receiver.edit { $0.ports.removeLast() }
        panel.choose(id, in: key)
        awaitOutput { self.panel.feedback == .unavailable && self.panel.outputs?.devices.count == 1 }
        receiver.edit { $0.current = nil }
        receiver.listener?(kAudioHardwarePropertyDefaultOutputDevice)
        awaitOutput { self.panel.feedback == .unreadable }
        XCTAssertNil(panel.outputs)
        receiver.edit { $0.current = kAudioObjectUnknown; $0.ports = [] }
        panel.reload(key)
        awaitOutput { self.panel.outputs?.devices.isEmpty == true }
        XCTAssertNil(panel.outputs?.current)
        XCTAssertEqual(receiver.state.writes, [42])
    }

    func testStopDuringPreflightCancelsTheWriteAndRetiresOldActionsAndListeners() throws {
        let (key, id) = try open()
        let old = try XCTUnwrap(receiver.listener)
        let gate = DispatchSemaphore(value: 0)
        let entered = DispatchSemaphore(value: 0)
        receiver.edit { $0.beforeCurrent = { entered.signal(); _ = gate.wait(timeout: .now() + 4) } }
        panel.choose(id, in: key)
        awaitOutput { self.receiver.state.reads == 2 }
        XCTAssertEqual(entered.wait(timeout: .now() + 1), .success)
        panel.stop()
        XCTAssertNil(panel.outputs)
        XCTAssertNil(receiver.listener)
        XCTAssertEqual(receiver.removals, 1)
        receiver.edit { $0.beforeCurrent = nil }
        gate.signal()
        _ = try open()
        defer { panel.stop() }
        XCTAssertNotEqual(panel.session, key)
        let reads = receiver.state.reads
        panel.choose(id, in: key)
        old(kAudioHardwarePropertyDefaultOutputDevice)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(receiver.state.reads, reads)
        XCTAssertTrue(receiver.state.writes.isEmpty)
    }

    func testLateReadCannotPublishNamesAcrossAReopen() throws {
        let gate = DispatchSemaphore(value: 0)
        let entered = DispatchSemaphore(value: 0)
        receiver.edit { $0.beforeCurrent = { entered.signal(); _ = gate.wait(timeout: .now() + 4) } }
        panel.start()
        defer { panel.stop() }
        awaitOutput { self.receiver.state.reads == 1 }
        XCTAssertEqual(entered.wait(timeout: .now() + 1), .success)
        panel.stop()
        receiver.edit { $0.beforeCurrent = nil; $0.ports = []; $0.current = kAudioObjectUnknown }
        var published = [String]()
        let observer = panel.$outputs.sink { published += $0?.devices.map(\.name) ?? [] }
        defer { observer.cancel() }
        panel.start()
        gate.signal()
        awaitOutput { self.panel.outputs?.devices.isEmpty == true }
        XCTAssertTrue(published.isEmpty)
        XCTAssertTrue(receiver.state.writes.isEmpty)
    }
}
