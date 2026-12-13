import AppKit

struct ShortcutKey: Codable, Hashable {
    let code: UInt16
    let modifiers: UInt32

    init?(code: UInt16, modifiers: UInt32) {
        self.code = code
        self.modifiers = modifiers
        guard isValid else { return nil }
    }

    init?(code: UInt16, flags: NSEvent.ModifierFlags) {
        guard !flags.contains(.function) else { return nil }
        self.init(code: code, modifiers: ShortcutConstants.modifiers.reduce(0) {
            flags.contains($1.flag) ? $0 | $1.mask : $0
        })
    }

    // Check decoded preferences by the same rules as new recordings.
    var isValid: Bool {
        let allowed = ShortcutConstants.modifiers.reduce(0) { $0 | $1.mask }
        return ShortcutConstants.keyNames[Int(code)] != nil && modifiers & ~allowed == 0
            && modifiers.nonzeroBitCount >= ShortcutConstants.minimumModifiers
    }

    static func modifierLabel(_ modifiers: UInt32) -> String {
        ShortcutConstants.modifiers.filter { modifiers & $0.mask != 0 }.map(\.symbol).joined()
    }

    var label: String {
        Self.modifierLabel(modifiers) + (ShortcutConstants.keyNames[Int(code)] ?? "")
    }
}
