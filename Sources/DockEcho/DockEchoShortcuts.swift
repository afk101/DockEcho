import AppKit
import Combine

struct ShortcutPreference: Codable, Equatable {
    let key: ShortcutKey
    let enabled: Bool
}

@MainActor
final class DockEchoShortcuts: ObservableObject {
    @Published private(set) var choices: [ShortcutAction: ShortcutPreference] = [:]
    @Published private(set) var feedback: [ShortcutAction: String] = [:]
    @Published private(set) var recording: ShortcutAction?
    @Published private(set) var trayEnabled = false
    @Published private(set) var searchEnabled = false
    @Published private var windowPinsAvailable = false
    @Published private var focusedWindowAvailable = false
    @Published private var toolsAvailable = false
    @Published private var browseAvailable = false
    @Published private(set) var pinsAvailable = false
    @Published private(set) var pinModifiers: UInt32?
    @Published private(set) var pinFeedback: String?

    private let defaults: UserDefaults
    private let registrar: ShortcutRegistrar
    private let notifications: NotificationCenter
    private let pointerDisplay: () -> CGDirectDisplayID?
    var onBrowseInvalidated: (() -> Void)?
    var onPreviousWindowChange: ((Bool) -> Void)?
    private var registrations: [ShortcutAction: Registration] = [:] {
        didSet {
            if let old = oldValue[.browseCopy], old.id != registrations[.browseCopy]?.id {
                onBrowseInvalidated?()
            }
            if oldValue[.previousWindow]?.id != registrations[.previousWindow]?.id {
                onPreviousWindowChange?(registrations[.previousWindow] != nil)
            }
        }
    }
    private var observer: AnyCancellable?
    private var pinRegistrations: [ShortcutKey: Registration] = [:]
    private var pinSets: PinSetStore?
    private var pinObserver: AnyCancellable?

    convenience init(defaults: UserDefaults = .standard) {
        self.init(defaults: defaults, registrar: CarbonShortcutRegistrar.shared, notifications: .default) {
            let point = NSEvent.mouseLocation
            return NSScreen.screens.first { $0.frame.contains(point) }.map(ScreenGeometry.displayID)
        }
    }

    init(defaults: UserDefaults, registrar: ShortcutRegistrar, notifications: NotificationCenter,
         pointerDisplay: @escaping () -> CGDirectDisplayID?) {
        self.defaults = defaults
        self.registrar = registrar
        self.notifications = notifications
        self.pointerDisplay = pointerDisplay
    }

    func start(pinSets: PinSetStore? = nil) {
        guard observer == nil else { return }
        observer = NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification, object: defaults)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshAvailability() }
        refreshAvailability()
        for action in ShortcutAction.allCases {
            guard let data = defaults.data(forKey: action.rawValue),
                  let choice = try? JSONDecoder().decode(ShortcutPreference.self, from: data),
                  choice.key.isValid else { continue }
            choices[action] = choice
            restore(action)
        }
        self.pinSets = pinSets
        pinObserver = pinSets?.changed.sink { [weak self] _ in self?.refreshPins() }
        if let mask = defaults.object(forKey: ShortcutConstants.pinModifiersKey) as? UInt32,
           ShortcutConstants.pinModifierChoices.contains(mask) { pinModifiers = mask }
        refreshPins()
    }

    func stop() {
        observer = nil
        pinObserver = nil
        pinSets = nil
        pinRegistrations.removeAll()
        pinsAvailable = false
        pinModifiers = nil
        pinFeedback = nil
        cancelRecording()
        registrations.removeAll()
        choices.removeAll()
        feedback.removeAll()
    }

    func refreshAvailability() {
        guard observer != nil else { return }
        refreshFileTray()
        refreshPins()
        let protected = defaults.presentationProtected
        let browse = !protected
        if browseAvailable != browse {
            browseAvailable = browse
            if !browse && recording == .browseCopy { cancelRecording() }
            restore(.browseCopy)
        }
        let allowed = !PreviewPrivacyRules(defaults).blocksPreviews
        if focusedWindowAvailable != allowed {
            focusedWindowAvailable = allowed
            let focused: [ShortcutAction] = [.moveFocusedWindow, .cycleSameScreen, .previousWindow]
            let directions = WindowMoveDirection.allCases
            for action in focused + directions.map(\.action) + directions.map(\.focusAction) {
                if !allowed && recording == action { cancelRecording() }
                restore(action)
            }
        }
        let search = defaults.windowSearchEnabled && !protected
        if searchEnabled != search {
            searchEnabled = search
            if !search && recording == .openWindowSearch { cancelRecording() }
            restore(.openWindowSearch)
        }
        let pins = defaults.windowPinsEnabled && !protected
        if windowPinsAvailable != pins {
            windowPinsAvailable = pins
            if !pins && recording == .openWindowPins { cancelRecording() }
            restore(.openWindowPins)
        }
        let tools = defaults.toolsAvailable
        if toolsAvailable != tools {
            toolsAvailable = tools
            if !tools && recording == .openTools { cancelRecording() }
            restore(.openTools)
        }
    }

    func refreshFileTray() {
        let enabled = defaults.fileTrayAvailable
        guard observer != nil, trayEnabled != enabled else { return }
        trayEnabled = enabled
        if !enabled && recording == .openFileTray { cancelRecording() }
        restore(.openFileTray)
    }

    private func refreshPins() {
        let available = pinSets?.canSwitch == true
        guard available != pinsAvailable else { return }
        pinsAvailable = available
        pinFeedback = nil
        if available, let pinModifiers {
            applyPinModifiers(pinModifiers, save: false)
        } else {
            pinRegistrations.removeAll()
        }
    }

    func setPinModifiers(_ modifiers: UInt32?) {
        guard observer != nil, recording == nil, modifiers == nil || pinsAvailable else { return }
        if modifiers == pinModifiers && !pinRegistrations.isEmpty { return }
        applyPinModifiers(modifiers, save: true)
    }

    private func applyPinModifiers(_ modifiers: UInt32?, save: Bool) {
        let next: [ShortcutKey: Registration]
        do {
            next = try modifiers.map(registerPins) ?? [:]
        } catch {
            let reason = error as? ShortcutRegistrationError == .conflict ? "有数字键已被占用。" : "无法注册数字快捷键。"
            pinFeedback = reason + (pinRegistrations.isEmpty ? "未生效，请换一组修饰键。" : "仍使用原快捷键。")
            return
        }
        guard modifiers == nil || pinSets?.canSwitch == true else { return }
        if save {
            let key = ShortcutConstants.pinModifiersKey
            defaults.set(modifiers, forKey: key)
            guard defaults.object(forKey: key) as? UInt32 == modifiers else {
                pinFeedback = "未能保存，仍使用原设置。"
                return
            }
        }
        pinRegistrations = next
        pinModifiers = modifiers
        pinFeedback = nil
    }

    /// Only publish a complete row. Throwing releases all trial tokens, never the working row.
    private func registerPins(_ modifiers: UInt32) throws -> [ShortcutKey: Registration] {
        var next = [ShortcutKey: Registration]()
        for (index, code) in ShortcutConstants.pinCodes.enumerated() {
            guard let key = ShortcutKey(code: code, modifiers: modifiers) else { throw ShortcutRegistrationError.unavailable }
            // Also respect saved commands temporarily suspended with their feature.
            if choices.values.contains(where: { $0.enabled && $0.key == key }) { throw ShortcutRegistrationError.conflict }
            let id = UUID()
            let token = try registrar.register(key) { [weak self] in
                self?.pressedPin(at: index, key: key, registration: id)
            }
            next[key] = (id, token)
        }
        return next
    }

    private func pressedPin(at index: Int, key: ShortcutKey, registration: UUID) {
        refreshAvailability()
        guard pinRegistrations[key]?.id == registration, pinsAvailable else { return }
        if recording != nil { return finishRecording(key) }
        guard let id = pointerDisplay(), id != 0 else { return }
        notifications.post(name: .dockEchoActivatePinRequested, object: nil,
                           userInfo: [ShortcutConstants.displayIDKey: id, ShortcutConstants.pinIndexKey: index])
    }

    func canRecord(_ action: ShortcutAction) -> Bool {
        guard observer != nil else { return false }
        switch action {
        case .toggleCopies, .enablePresentationProtection: return true
        case .openFileTray: return trayEnabled
        case .openWindowSearch: return searchEnabled
        case .openWindowPins: return windowPinsAvailable
        case .moveFocusedWindow, .cycleSameScreen, .previousWindow,
             .focusLeft, .focusRight, .focusUp, .focusDown,
             .moveWindowLeft, .moveWindowRight, .moveWindowUp, .moveWindowDown:
            return focusedWindowAvailable
        case .openTools: return toolsAvailable
        case .browseCopy: return browseAvailable
        }
    }

    func beginRecording(_ action: ShortcutAction) {
        guard canRecord(action) else { return }
        recording = action
    }

    func cancelRecording() {
        recording = nil
    }

    func finishRecording(_ key: ShortcutKey?) {
        guard let action = recording else { return }
        cancelRecording()
        guard let key, key.isValid else {
            feedback[action] = "未保存。" + ShortcutConstants.recordingHint
            return
        }
        save(ShortcutPreference(key: key, enabled: true), for: action)
    }

    func setEnabled(_ enabled: Bool, for action: ShortcutAction) {
        guard let key = choices[action]?.key else { return }
        cancelRecording()
        save(ShortcutPreference(key: key, enabled: enabled), for: action)
    }

    func delete(_ action: ShortcutAction) {
        cancelRecording()
        save(nil, for: action)
    }

    private func save(_ choice: ShortcutPreference?, for action: ShortcutAction) {
        var candidate: Registration?
        if let choice, choice.enabled {
            guard canRecord(action), let next = prepare(choice.key, for: action) else { return }
            candidate = next
        }
        if !commit(choice, for: action, registration: candidate) {
            feedback[action] = saveFailure(for: action)
        }
    }

    private func saveFailure(for action: ShortcutAction) -> String {
        guard let choice = choices[action] else { return ShortcutConstants.saveFailedUnset }
        guard choice.enabled else { return ShortcutConstants.saveFailedDisabled }
        return registrations[action] == nil ? ShortcutConstants.saveFailedInactive : ShortcutConstants.saveFailedActive
    }

    private func restore(_ action: ShortcutAction) {
        feedback[action] = nil
        guard canRecord(action), let choice = choices[action], choice.enabled else {
            registrations[action] = nil
            return
        }
        registrations[action] = prepare(choice.key, for: action)
    }

    // A file must not enable a feature just to make its shortcut available.
    // Never release the old token before the new registration and storage both succeed.
    func importChoice(_ choice: ShortcutPreference, for action: ShortcutAction,
                      whileCurrent: () -> Bool) -> TransferResult {
        guard choice.key.isValid, whileCurrent(), !defaults.presentationProtected else { return .stale }
        guard canRecord(action) else { return .inactive }
        if pinRegistrations[choice.key] != nil ||
            choices.contains(where: { $0.key != action && $0.value.key == choice.key }) { return .conflict }
        let candidate: Registration?
        do {
            candidate = choice.enabled ? try registration(choice.key, for: action) : nil
        } catch {
            return error as? ShortcutRegistrationError == .conflict ? .conflict : .unavailable
        }
        guard whileCurrent(), !defaults.presentationProtected, canRecord(action) else { return .stale }
        return commit(choice, for: action, registration: candidate) ? .applied : .failed
    }

    /// Keep the old registration live until readback succeeds. An unpublished candidate
    /// drops its token on failure and its ID can never match a later press.
    private func commit(_ choice: ShortcutPreference?, for action: ShortcutAction, registration candidate: Registration?) -> Bool {
        if let choice {
            guard let data = try? JSONEncoder().encode(choice) else { return false }
            defaults.set(data, forKey: action.rawValue)
            guard defaults.data(forKey: action.rawValue) == data else { return false }
        } else {
            defaults.removeObject(forKey: action.rawValue)
            guard defaults.object(forKey: action.rawValue) == nil else { return false }
        }
        registrations[action] = candidate
        feedback[action] = nil
        choices[action] = choice
        return true
    }

    private typealias Registration = (id: UUID, token: AnyCancellable)

    private func registration(_ key: ShortcutKey, for action: ShortcutAction) throws -> Registration {
        if let current = registrations[action], choices[action]?.key == key { return current }
        if pinRegistrations[key] != nil || registrations.keys.contains(where: { $0 != action && choices[$0]?.key == key }) {
            throw ShortcutRegistrationError.conflict
        }
        let id = UUID()
        let token = try registrar.register(key) { [weak self] in
            self?.pressed(key, for: action, registration: id)
        }
        return (id, token)
    }

    /// Acquire before replacing the old token: a conflict changes neither the working key nor its saved value.
    private func prepare(_ key: ShortcutKey, for action: ShortcutAction) -> Registration? {
        do {
            return try registration(key, for: action)
        } catch {
            let reason = error as? ShortcutRegistrationError == .conflict ? "快捷键已被占用。" : "无法注册快捷键。"
            feedback[action] = reason + (registrations[action] == nil ? "未生效，请重新录制。" : "仍使用原快捷键。")
            return nil
        }
    }

    func isCurrent(_ registration: UUID, for action: ShortcutAction) -> Bool {
        recording == nil && canRecord(action) && registrations[action]?.id == registration
    }

    private func pressed(_ key: ShortcutKey, for action: ShortcutAction, registration: UUID) {
        refreshAvailability()
        guard registrations[action]?.id == registration, choices[action]?.key == key else { return }
        // A chord already owned by DockEcho arrives here instead of the local recorder.
        if recording != nil {
            finishRecording(key)
            return
        }
        let request: Notification.Name
        switch action {
        case .toggleCopies: return notifications.post(name: .dockEchoToggleCopiesRequested, object: nil)
        case .enablePresentationProtection:
            guard !defaults.presentationProtected else { return }
            return notifications.post(name: .dockEchoEnablePresentationRequested, object: registration)
        case .openFileTray: request = .dockEchoOpenFileTrayRequested
        case .openWindowSearch: request = .dockEchoOpenWindowSearchRequested
        case .openWindowPins: request = .dockEchoOpenWindowPinsRequested
        case .openTools: request = .dockEchoOpenToolsRequested
        case .cycleSameScreen:
            return notifications.post(name: .dockEchoCycleSameScreenRequested, object: registration)
        case .focusLeft, .focusRight, .focusUp, .focusDown:
            return notifications.post(name: .dockEchoAdjacentFocusRequested, object: registration)
        case .previousWindow:
            return notifications.post(name: .dockEchoPreviousWindowRequested, object: registration)
        case .browseCopy:
            guard let id = pointerDisplay(), id != 0 else { return }
            return notifications.post(name: .dockEchoBrowseCopyRequested, object: registration,
                                      userInfo: [ShortcutConstants.displayIDKey: id])
        case .moveWindowLeft, .moveWindowRight, .moveWindowUp, .moveWindowDown:
            return notifications.post(name: .dockEchoMoveFocusedWindowRequested, object: registration)
        case .moveFocusedWindow:
            // 下一屏以焦点窗为准，不能依赖指针所在屏。仅在指针模式记录按键时的目标。
            let pointer = defaults.focusedWindowTarget == .pointer ? pointerDisplay() : nil
            return notifications.post(name: .dockEchoMoveFocusedWindowRequested, object: registration,
                                      userInfo: pointer.map { [ShortcutConstants.displayIDKey: $0] })
        }
        guard canRecord(action), let id = pointerDisplay(), id != 0 else { return }
        notifications.post(name: request, object: nil, userInfo: [ShortcutConstants.displayIDKey: id])
    }
}
