import AppKit
import Combine

/// Watch only the original owners of a pair or picker. Polling the current focus at key-down
/// would miss B → C → B, even if all three windows belong to the same app.
final class WindowReturnWatch: Cancellable {
    private let members: [PairWindow]
    private let invalidate: () -> Void
    private var observers = [pid_t: AXObserver]()
    private var workspace = Set<AnyCancellable>()

    static func observe(_ members: [PairWindow], invalidate: @escaping () -> Void) -> AnyCancellable? {
        let watch = WindowReturnWatch(members, invalidate: invalidate)
        guard watch.start() else { watch.cancel(); return nil }
        return AnyCancellable(watch)
    }

    private init(_ members: [PairWindow], invalidate: @escaping () -> Void) {
        self.members = members
        self.invalidate = invalidate
    }

    func cancel() {
        workspace.removeAll()
        for observer in observers.values {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        observers.removeAll()
    }

    private func start() -> Bool {
        let center = NSWorkspace.shared.notificationCenter
        center.publisher(for: NSWorkspace.didActivateApplicationNotification).sink { [weak self] note in
            guard let self else { return }
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if app == nil || !self.members.contains(where: { $0.owner.process == app }) { self.invalidate() }
        }.store(in: &workspace)
        center.publisher(for: NSWorkspace.didTerminateApplicationNotification).sink { [weak self] note in
            guard let self, let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  self.members.contains(where: { $0.owner.process == app }) else { return }
            self.invalidate()
        }.store(in: &workspace)

        let context = Unmanaged.passUnretained(self).toOpaque()
        for member in members {
            let pid = member.owner.pid
            if observers[pid] == nil {
                var created: AXObserver?
                guard AXObserverCreate(pid, Self.callback, &created) == .success, let observer = created,
                      AXObserverAddNotification(observer, AXUIElementCreateApplication(pid),
                                                kAXFocusedWindowChangedNotification as CFString, context) == .success
                else { return false }
                observers[pid] = observer
                CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
            }
            guard let observer = observers[pid],
                  AXObserverAddNotification(observer, member.target.element,
                                            kAXUIElementDestroyedNotification as CFString, context) == .success
            else { return false }
        }
        return true
    }

    private static let callback: AXObserverCallback = { _, element, notification, context in
        guard let context else { return }
        let watch = Unmanaged<WindowReturnWatch>.fromOpaque(context).takeUnretainedValue()
        // Use the event's member, not a fresh read which could already report B again.
        if notification as String == kAXUIElementDestroyedNotification ||
            !watch.members.contains(where: { CFEqual($0.target.element, element) }) {
            watch.invalidate()
        }
    }
}

extension WindowReturnController {
    static func observePair(_ first: PairWindow, _ second: PairWindow,
                            _ invalidate: @escaping () -> Void) -> AnyCancellable? {
        WindowReturnWatch.observe([first, second], invalidate: invalidate)
    }
}
