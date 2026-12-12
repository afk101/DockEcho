import AppKit
import XCTest
@testable import DockEcho

/// Inspects the actual descriptor just before transport. Never invokes a live Music API.
private final class MusicReceiver {
    var lookups: [String] = []
    var targets = [
        ToolMusic.Target(bundleID: "example.other", path: "/System/Applications/Music.app", pid: 7),
        ToolMusic.Target(bundleID: "com.apple.Music", path: "/other/Music.app", pid: 8),
        ToolMusic.Target(bundleID: "com.apple.Music", path: "/System/Applications/Music.app", pid: 4321)
    ]
    var commands: [String] = []
    var replyCode: Int32 = 0
    var failure: Int?

    func lookup(_ id: String) -> [ToolMusic.Target] {
        lookups.append(id)
        return targets
    }

    func receive(_ event: NSAppleEventDescriptor) throws -> NSAppleEventDescriptor {
        let target = try XCTUnwrap(event.attributeDescriptor(forKeyword: AEKeyword(keyAddressAttr)))
        XCTAssertEqual(target.descriptorType, DescType(typeKernelProcessID))
        XCTAssertEqual(target.data, withUnsafeBytes(of: pid_t(4321)) { Data($0) })
        XCTAssertNil(event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject)))
        XCTAssertEqual(event.numberOfItems, 0)
        let bytes = [event.eventClass.bigEndian, event.eventID.bigEndian]
        commands.append(bytes.withUnsafeBytes { String(decoding: $0, as: UTF8.self) })
        if let failure { throw NSError(domain: NSOSStatusErrorDomain, code: failure) }
        let reply = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEAnswer),
                                           targetDescriptor: nil, returnID: 0, transactionID: 0)
        reply.setParam(NSAppleEventDescriptor(int32: replyCode), forKeyword: AEKeyword(keyErrorNumber))
        return reply
    }
}

final class ToolMusicTests: XCTestCase {
    func testFourDistinctCommandsToSystemMusicOnly() async {
        let receiver = MusicReceiver()
        let player = ToolMusic(lookup: receiver.lookup, send: receiver.receive)
        XCTAssertEqual(receiver.lookups, [])
        XCTAssertEqual(receiver.commands, [])
        for command in [MusicCommand.previous, .play, .pause, .next] {
            let result = await player.perform(command)
            XCTAssertNil(result)
        }
        XCTAssertEqual(receiver.lookups, Array(repeating: "com.apple.Music", count: 4))
        XCTAssertEqual(receiver.commands, ["hookPrev", "hookPlay", "hookPaus", "hookNext"])
        receiver.targets.removeLast()
        let missing = await player.perform(.play)
        XCTAssertTrue(missing?.contains("先打开") == true)
        XCTAssertEqual(receiver.commands.count, 4)
    }

    func testPermissionFailureRetryAndTimeoutWithoutReplay() async {
        let receiver = MusicReceiver()
        let player = ToolMusic(lookup: receiver.lookup, send: receiver.receive)
        receiver.failure = -1743
        let denied = await player.perform(.play)
        XCTAssertTrue(denied?.contains("自动化") == true)
        XCTAssertTrue(denied?.contains("DockEcho") == true)
        receiver.failure = nil
        receiver.replyCode = -1744
        let consent = await player.perform(.pause)
        XCTAssertEqual(consent, denied)
        receiver.replyCode = 0
        let success = await player.perform(.play)
        XCTAssertNil(success)
        receiver.replyCode = -1712
        let timeout = await player.perform(.next)
        XCTAssertTrue(timeout?.contains("未及时响应") == true)
        XCTAssertEqual(receiver.commands, ["hookPlay", "hookPaus", "hookPlay", "hookNext"])
    }
}
