import Carbon.HIToolbox
import Combine
import Foundation

enum ShortcutRegistrationError: Error {
    case conflict, unavailable
}

@MainActor
protocol ShortcutRegistrar: AnyObject {
    func register(_ key: ShortcutKey, onPress: @escaping () -> Void) throws -> AnyCancellable
}

/// The application event target receives only explicitly registered chords, not a stream of keystrokes.
@MainActor
final class CarbonShortcutRegistrar: ShortcutRegistrar {
    static let shared = CarbonShortcutRegistrar()

    private var handler: EventHandlerRef?
    private var nextID: UInt32 = 0
    private var callbacks: [UInt32: () -> Void] = [:]
    private var pressed: Set<UInt32> = []

    private init() {}

    func register(_ key: ShortcutKey, onPress: @escaping () -> Void) throws -> AnyCancellable {
        guard key.isValid else { throw ShortcutRegistrationError.unavailable }
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr, let entries = list?.takeRetainedValue() as? [[String: Any]]
        else { throw ShortcutRegistrationError.unavailable }
        if Self.isReserved(key, in: entries) { throw ShortcutRegistrationError.conflict }

        try installHandler()
        nextID &+= 1
        let id = EventHotKeyID(signature: ShortcutConstants.signature, id: nextID)
        var ref: EventHotKeyRef?
        let result = RegisterEventHotKey(UInt32(key.code), key.modifiers, id, GetApplicationEventTarget(),
                                         UInt32(kEventHotKeyExclusive), &ref)
        guard result == noErr, let ref else {
            removeHandlerIfIdle()
            throw result == eventHotKeyExistsErr ? ShortcutRegistrationError.conflict : .unavailable
        }
        callbacks[id.id] = onPress
        return AnyCancellable { [self] in
            callbacks[id.id] = nil
            pressed.remove(id.id)
            UnregisterEventHotKey(ref)
            removeHandlerIfIdle()
        }
    }

    static func isReserved(_ key: ShortcutKey, in entries: [[String: Any]]) -> Bool {
        entries.contains {
            $0[kHISymbolicHotKeyEnabled as String] as? Bool == true &&
            $0[kHISymbolicHotKeyCode as String] as? UInt16 == key.code &&
            $0[kHISymbolicHotKeyModifiers as String] as? UInt32 == key.modifiers
        }
    }

    private func installHandler() throws {
        guard handler == nil else { return }
        var events = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        let result = InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            guard let event else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard status == noErr, id.signature == ShortcutConstants.signature else { return OSStatus(eventNotHandledErr) }
            return MainActor.assumeIsolated {
                CarbonShortcutRegistrar.shared.receive(id.id, isDown: GetEventKind(event) == kEventHotKeyPressed)
            }
        }, events.count, &events, nil, &handler)
        guard result == noErr, handler != nil else { throw ShortcutRegistrationError.unavailable }
    }

    private func receive(_ id: UInt32, isDown: Bool) -> OSStatus {
        guard let callback = callbacks[id] else { return OSStatus(eventNotHandledErr) }
        if isDown {
            if pressed.insert(id).inserted { callback() }
        } else {
            pressed.remove(id)
        }
        return noErr
    }

    private func removeHandlerIfIdle() {
        guard callbacks.isEmpty, let handler else { return }
        RemoveEventHandler(handler)
        self.handler = nil
    }
}
