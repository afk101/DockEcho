import Carbon.HIToolbox
import SwiftUI

/// Only this focused button handles recording. No keyboard monitor, event tap, or synthesized key events.
@MainActor
final class ShortcutRecordButton: NSButton {
    let command: ShortcutAction
    private weak var shortcuts: DockEchoShortcuts?

    init(command: ShortcutAction, shortcuts: DockEchoShortcuts) {
        self.command = command
        self.shortcuts = shortcuts
        super.init(frame: .zero)
        bezelStyle = .rounded
        setButtonType(.momentaryPushIn)
        target = self
        action = #selector(toggleRecording)
        refresh()
    }

    required init?(coder: NSCoder) { nil }

    override var acceptsFirstResponder: Bool { true }

    func refresh() {
        guard let shortcuts else { return }
        isEnabled = shortcuts.canRecord(command)
        if shortcuts.recording == command {
            title = "取消录制"
        } else if let choice = shortcuts.choices[command] {
            title = choice.enabled ? "重新录制…" : "录制并启用…"
        } else {
            title = "录制…"
        }
        setAccessibilityLabel("\(command.title)：\(title)")
        let feedback = shortcuts.recording == command ? nil : shortcuts.feedback[command]
        let scope: String
        switch command {
        case .browseCopy: scope = ShortcutConstants.browseHelp
        case .cycleSameScreen: scope = ShortcutConstants.cycleHelp
        case .previousWindow: scope = ShortcutConstants.previousHelp
        case .focusLeft, .focusRight, .focusUp, .focusDown: scope = ShortcutConstants.focusHelp
        case .moveWindowLeft, .moveWindowRight, .moveWindowUp, .moveWindowDown:
            scope = FocusedWindowMoveDefaults.directionHelp
        default: scope = ""
        }
        setAccessibilityHelp(feedback ?? (scope + ShortcutConstants.recordingHint))
    }

    @objc private func toggleRecording() {
        guard let shortcuts else { return }
        if shortcuts.recording == command {
            shortcuts.cancelRecording()
        } else if window?.makeFirstResponder(self) == true {
            shortcuts.beginRecording(command)
        }
    }

    override func resignFirstResponder() -> Bool {
        if shortcuts?.recording == command { shortcuts?.cancelRecording() }
        return super.resignFirstResponder()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        consume(event) || super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if !consume(event) { super.keyDown(with: event) }
    }

    private func consume(_ event: NSEvent) -> Bool {
        guard let shortcuts, shortcuts.recording == command, window?.firstResponder === self,
              event.type == .keyDown else { return false }
        if event.isARepeat { return true }
        switch Int(event.keyCode) {
        case kVK_Tab:
            shortcuts.cancelRecording()
            return false // Preserve normal keyboard navigation.
        case kVK_Escape:
            shortcuts.cancelRecording()
        case kVK_Delete, kVK_ForwardDelete:
            if event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty {
                shortcuts.delete(command)
            } else {
                shortcuts.finishRecording(nil)
            }
        default:
            shortcuts.finishRecording(ShortcutKey(code: event.keyCode, flags: event.modifierFlags))
        }
        return true
    }
}

@MainActor
struct ShortcutRecorder: NSViewRepresentable {
    let command: ShortcutAction
    @ObservedObject var shortcuts: DockEchoShortcuts

    func makeNSView(context: Context) -> ShortcutRecordButton {
        ShortcutRecordButton(command: command, shortcuts: shortcuts)
    }

    func updateNSView(_ button: ShortcutRecordButton, context: Context) {
        button.refresh()
    }
}
