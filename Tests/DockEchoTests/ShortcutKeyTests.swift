import AppKit
import Carbon.HIToolbox
import XCTest
@testable import DockEcho

final class ShortcutKeyTests: XCTestCase {
    func testPhysicalKeysNormalizeModifiersAndRoundTrip() throws {
        let key = try XCTUnwrap(ShortcutKey(code: UInt16(kVK_ANSI_D), flags: [.capsLock, .command, .option]))
        XCTAssertEqual(key.label, "⌥⌘D")
        XCTAssertEqual(key.modifiers, UInt32(cmdKey | optionKey))
        XCTAssertEqual(try JSONDecoder().decode(ShortcutKey.self, from: JSONEncoder().encode(key)), key)
        XCTAssertEqual(ShortcutKey(code: UInt16(kVK_Space), flags: [.control, .shift])?.label, "⌃⇧空格")
    }

    func testRejectsBareAndInvalidKeysAndMalformedSavedPreferences() throws {
        XCTAssertNil(ShortcutKey(code: UInt16(kVK_ANSI_C), flags: []))
        XCTAssertNil(ShortcutKey(code: UInt16(kVK_ANSI_C), flags: .command))
        XCTAssertNil(ShortcutKey(code: UInt16(kVK_ANSI_C), flags: [.command, .control, .function]))
        XCTAssertNil(ShortcutKey(code: UInt16(kVK_Escape), flags: [.command, .option]))
        for raw in [#"{"code":0,"modifiers":0}"#, #"{"code":0,"modifiers":99999}"#,
                    #"{"code":65535,"modifiers":2304}"#] {
            let key = try JSONDecoder().decode(ShortcutKey.self, from: Data(raw.utf8))
            XCTAssertFalse(key.isValid)
        }
    }

    @MainActor func testOnlyMatchingEnabledSystemChordsAreReserved() throws {
        let key = try XCTUnwrap(ShortcutKey(code: UInt16(kVK_ANSI_D), flags: [.command, .option]))
        var entry: [String: Any] = [
            kHISymbolicHotKeyCode as String: NSNumber(value: key.code),
            kHISymbolicHotKeyModifiers as String: NSNumber(value: key.modifiers),
            kHISymbolicHotKeyEnabled as String: NSNumber(value: true)
        ]
        XCTAssertTrue(CarbonShortcutRegistrar.isReserved(key, in: [entry]))
        entry[kHISymbolicHotKeyEnabled as String] = false
        XCTAssertFalse(CarbonShortcutRegistrar.isReserved(key, in: [entry]))
        entry[kHISymbolicHotKeyEnabled as String] = true
        entry[kHISymbolicHotKeyCode as String] = kVK_ANSI_E
        XCTAssertFalse(CarbonShortcutRegistrar.isReserved(key, in: [entry]))
    }
}
