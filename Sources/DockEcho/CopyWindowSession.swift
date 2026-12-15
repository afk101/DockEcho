import AppKit
import Combine

/// Explicit keyboard choice never uses the click fallback. Hold one snapshot through Return,
/// including the delayed raise; neither a re-sort nor a replacement can inherit a row.
@MainActor
final class CopyWindowSession {
    let placement: PreviewPlacement
    private let previews: PreviewController
    private let defaults: UserDefaults
    private let screen: NSScreen
    private var choice: ClickWindowChoice
    private var observations = Set<AnyCancellable>()
    private var read: Task<Void, Never>?
    private var cancelled = false
    private var onCancel: (() -> Void)?

    init?(for item: DockItem, at icon: HoverTarget, previews: PreviewController, defaults: UserDefaults) {
        guard defaults.chooseWindowWithArrows,
              let (choice, placement) = previews.windowChoice(for: item, at: icon) else { return nil }
        self.placement = placement
        self.choice = choice
        self.previews = previews
        self.defaults = defaults
        screen = icon.screen
    }

    deinit { read?.cancel() }

    private var allowed: Bool {
        !cancelled && defaults.chooseWindowWithArrows && previews.permitsWindowChoice(choice)
    }

    func load(cancel: @escaping () -> Void, show: @escaping ([PreviewGroup]) -> Void) {
        onCancel = cancel
        previews.privacy.invalidated.sink { [weak self] in self?.invalidate() }.store(in: &observations)
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.willSleepNotification] {
            NSWorkspace.shared.notificationCenter.publisher(for: name)
                .sink { [weak self] _ in self?.invalidate() }.store(in: &observations)
        }
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification, object: defaults)
            .sink { [weak self] _ in self?.checkAccess() }.store(in: &observations)

        let finish: @MainActor ([ClickWindowChoice.Row]) -> Void = { [weak self] rows in
            guard let self, self.checkAccess() else { return }
            self.choice.rows = rows
            show(self.choice.groups(on: self.screen, sort: self.previews.preferences.sort))
        }
        read = Task.detached(priority: .userInitiated) { [weak self, choice] in
            var snapshot = choice
            snapshot.rows = choice.read(includeSingle: true) { Task.isCancelled }
            guard !Task.isCancelled else { return }
            await finish(snapshot.rows)
            // Only recheck membership and source, never reread titles or change the selection.
            let windows = snapshot.rows.map(\.window)
            while !windows.isEmpty && !Task.isCancelled {
                try? await Task.sleep(nanoseconds: CopyFocusStyle.validationInterval)
                guard !Task.isCancelled, await self?.checkAccess() == true else { return }
                if !snapshot.current(windows) {
                    await self?.invalidate()
                    return
                }
            }
        }
    }

    @discardableResult private func checkAccess() -> Bool {
        guard allowed else { invalidate(); return false }
        return true
    }

    private func invalidate() {
        cancelled = true
        read?.cancel()
        onCancel?()
        onCancel = nil
    }

    func focus(_ window: WindowInfo) {
        read?.cancel()
        onCancel = nil
        guard allowed, choice.current([window]) else { return }
        previews.focusChoice(window, .keyboardChoice) { [self] in allowed && choice.current([window]) }
    }
}
