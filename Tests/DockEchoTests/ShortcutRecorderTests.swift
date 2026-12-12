import Carbon.HIToolbox
import SwiftUI
import XCTest
@testable import DockEcho

final class ShortcutRecorderTests: XCTestCase {
    @MainActor private func key(_ code: Int, _ flags: NSEvent.ModifierFlags = [],
                                repeat isRepeat: Bool = false) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                      timestamp: 0, windowNumber: 0, context: nil, characters: "",
                                      charactersIgnoringModifiers: "", isARepeat: isRepeat, keyCode: UInt16(code)))
    }

    @MainActor func testLocalButtonRecordsCommandEquivalentCancelsRebindsAndDeletesWithoutPostingEvents() throws {
        _ = NSApplication.shared
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let shortcuts = f.makeManager()
        shortcuts.start()
        defer { shortcuts.stop() }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 340, height: 90),
                              styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let button = ShortcutRecordButton(command: .toggleCopies, shortcuts: shortcuts)
        window.contentView?.addSubview(button)
        button.sizeToFit()
        XCTAssertFalse(window.isVisible)
        button.performClick(nil)
        XCTAssertEqual(shortcuts.recording, .toggleCopies)
        button.refresh()
        XCTAssertEqual(button.title, "取消录制")
        XCTAssertTrue(window.performKeyEquivalent(with: try key(kVK_ANSI_D, [.command, .option])))
        XCTAssertEqual(shortcuts.choices[.toggleCopies]?.key, f.first)
        XCTAssertNil(shortcuts.recording)
        button.refresh()
        XCTAssertEqual(button.title, "重新录制…")

        button.performClick(nil)
        button.keyDown(with: try key(kVK_ANSI_T, [.control, .shift], repeat: true))
        XCTAssertEqual(shortcuts.recording, .toggleCopies)
        button.keyDown(with: try key(kVK_Escape))
        XCTAssertEqual(shortcuts.choices[.toggleCopies]?.key, f.first)
        XCTAssertNil(shortcuts.recording)
        button.performClick(nil)
        window.makeFirstResponder(nil)
        XCTAssertNil(shortcuts.recording)

        button.performClick(nil)
        button.keyDown(with: try key(kVK_ANSI_T, [.control, .shift]))
        XCTAssertEqual(shortcuts.choices[.toggleCopies]?.key, f.second)
        button.performClick(nil)
        button.keyDown(with: try key(kVK_ANSI_A))
        XCTAssertEqual(shortcuts.choices[.toggleCopies]?.key, f.second)
        XCTAssertNotNil(shortcuts.feedback[.toggleCopies])
        button.performClick(nil)
        button.keyDown(with: try key(kVK_Delete, .command))
        XCTAssertEqual(shortcuts.choices[.toggleCopies]?.key, f.second)
        button.performClick(nil)
        _ = button.performKeyEquivalent(with: try key(kVK_Tab))
        XCTAssertNil(shortcuts.recording)
        button.performClick(nil)
        button.keyDown(with: try key(kVK_Delete))
        XCTAssertTrue(shortcuts.choices.isEmpty)
        XCTAssertTrue(f.registrar.callbacks.isEmpty)
        XCTAssertFalse(window.isVisible)
    }

    @MainActor func testLightAndDarkSettingsWrapAtNarrowWidthWithoutSideEffects() async {
        _ = NSApplication.shared
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        f.defaults.set(true, forKey: "fileTrayEnabled")
        let shortcuts = f.makeManager()
        shortcuts.start()
        defer { shortcuts.stop() }
        shortcuts.beginRecording(.openFileTray)
        shortcuts.finishRecording(f.second)
        let login = LoginItemSettings(service: LoginItemService(status: { .requiresApproval },
            setEnabled: { _ in XCTFail("Unexpected login item change") },
            openSettings: { XCTFail("Unexpected settings navigation"); return false }))
        let updates = ReleaseSettings(lookup: { .available("v2.0.1") },
                                      open: { _ in XCTFail("Unexpected page navigation"); return false })
        await updates.check()
        let groups = SystemSettingsGroups(login: login, updates: updates, shortcuts: shortcuts)
        for scheme in [ColorScheme.light, .dark] {
            let wide = NSHostingView(rootView: groups.environment(\.colorScheme, scheme).frame(width: 560))
            let narrow = NSHostingView(rootView: groups.environment(\.colorScheme, scheme).frame(width: 340))
            XCTAssertEqual(narrow.fittingSize.width, 340)
            XCTAssertEqual(wide.fittingSize.width, 560)
            XCTAssertGreaterThan(narrow.fittingSize.height, wide.fittingSize.height)
            XCTAssertGreaterThan(wide.fittingSize.height, 0)
        }
        XCTAssertEqual(f.registrar.attempts, 1, "Rendering settings should never register a shortcut.")
    }
}
