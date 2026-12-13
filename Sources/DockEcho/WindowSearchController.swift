import AppKit
import Combine

@MainActor
final class WindowSearchController {
    private let defaults: UserDefaults
    private let privacy: PreviewPrivacy
    private let catalog: WindowSearchCatalog
    private let applications: (Bool) -> [WindowSearchApp]
    private let hasAccess: () -> Bool
    private let explainAccess: () -> Void
    private let present: (WindowSearchPanel) -> Void
    private let focus: (WindowInfo) -> Void
    private let reads = OperationQueue()
    private var subscriptions = Set<AnyCancellable>()
    private var pending = 0
    private var frontOnly = false
    private var checkingSources = false
    private(set) var panel: WindowSearchPanel?

    init(defaults: UserDefaults, privacy: PreviewPrivacy, catalog: WindowSearchCatalog = WindowSearchCatalog(),
         applications: @escaping @MainActor (Bool) -> [WindowSearchApp] = { WindowSearchApp.current(frontOnly: $0) },
         hasAccess: @escaping () -> Bool = { Permissions.accessibility },
         present: @escaping @MainActor (WindowSearchPanel) -> Void = { $0.makeKeyAndOrderFront(nil) },
         focus: @escaping @MainActor (WindowInfo) -> Void = { WindowActions.focus($0) },
         explainAccess: @escaping () -> Void) {
        self.defaults = defaults
        self.privacy = privacy
        self.catalog = catalog
        self.applications = applications
        self.hasAccess = hasAccess
        self.present = present
        self.focus = focus
        self.explainAccess = explainAccess
        reads.qualityOfService = .userInitiated
        reads.maxConcurrentOperationCount = WindowSearchDefaults.concurrentReads
    }

    func show(on screen: NSScreen) {
        dismiss()
        guard defaults.windowSearchEnabled,
              let frame = WindowSearchPanel.placement(in: screen.visibleFrame) else { return }
        let context = WindowSearchContext(policy: privacy.policy(), destination: ScreenGeometry.displayKey(screen), panel: frame)
        guard context.policy.allowsPanel(on: context.destination, frame: frame) else { return }
        guard hasAccess() else { explainAccess(); return }
        frontOnly = defaults.windowSearchFrontOnly
        let apps = applications(frontOnly).filter(context.allows)
        let panel = WindowSearchPanel(frame: frame, frontOnly: frontOnly, destination: context.destination)
        self.panel = panel
        panel.onDismiss = { [weak self] in self?.dismiss() }
        panel.onChoose = { [weak self] in self?.choose($0, context) }
        observeChanges(context)
        present(panel)
        guard self.panel === panel, panel.makeFirstResponder(panel.query), valid(context, panel) else {
            dismiss()
            return
        }
        pending = apps.count
        if apps.isEmpty { panel.append([], finished: true) }
        for app in apps {
            submit(context, panel, work: { [catalog] operation in
                catalog.read(app, in: context) { operation.isCancelled }
            }) { owner, panel, results in
                owner.pending -= 1
                panel.append(context.allows(app) ? results : [], finished: owner.pending == 0)
            }
        }
    }

    func dismiss() {
        reads.cancelAllOperations()
        subscriptions.removeAll()
        checkingSources = false
        panel?.clear()
        panel = nil
    }

    func settingsChanged() {
        guard panel != nil else { return }
        if !defaults.windowSearchEnabled || frontOnly != defaults.windowSearchFrontOnly { dismiss() }
    }

    private func observeChanges(_ context: WindowSearchContext) {
        privacy.invalidated.sink { [weak self] in self?.dismiss() }.store(in: &subscriptions)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.activeSpaceDidChangeNotification)
            .sink { [weak self] _ in self?.dismiss() }.store(in: &subscriptions)
        guard context.policy.rules.checkSources else { return }
        Timer.publish(every: PreviewSwitchConstants.sourceCheckInterval, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in self?.checkSources(context) }.store(in: &subscriptions)
    }

    /// Do not leave a visible title behind when a window is dragged across a privacy boundary.
    private func checkSources(_ context: WindowSearchContext) {
        guard let panel, !checkingSources, !panel.all.isEmpty else { return }
        checkingSources = true
        submit(context, panel, work: { [catalog, results = panel.all] operation in
            results.allSatisfy { !operation.isCancelled && catalog.sameSource($0, in: context) }
        }) { owner, _, allowed in
            owner.checkingSources = false
            if !allowed { owner.dismiss() }
        }
    }

    private func choose(_ result: WindowSearchResult, _ context: WindowSearchContext) {
        guard let panel else { return }
        let revision = panel.revision
        submit(context, panel, work: { [catalog] _ in
            catalog.stillPresent(result, in: context)
        }) { owner, panel, present in
            guard panel.revision == revision else { return }
            owner.dismiss()
            guard present, context.allows(result.app) else { return }
            owner.focus(result.window)
        }
    }

    private func valid(_ context: WindowSearchContext, _ panel: WindowSearchPanel) -> Bool {
        let current = privacy.policy()
        return defaults.windowSearchEnabled && frontOnly == defaults.windowSearchFrontOnly &&
            current.rules == context.policy.rules && current.displays == context.policy.displays &&
            current.allowsPanel(on: context.destination, frame: panel.frame) && hasAccess()
    }

    /// Separate AX calls per app. Cancellation stops future reads, not a synchronous call
    /// already in flight. The one-use panel is also the identity of the batch on delivery.
    private func submit<T>(_ context: WindowSearchContext, _ panel: WindowSearchPanel,
                           work: @escaping (Operation) -> T,
                           receive: @escaping (WindowSearchController, WindowSearchPanel, T) -> Void) {
        let operation = BlockOperation()
        operation.addExecutionBlock { [weak self, weak panel, weak operation] in
            guard let operation, !operation.isCancelled else { return }
            let value = work(operation)
            guard !operation.isCancelled else { return }
            DispatchQueue.main.async { [weak self, weak panel] in
                guard let self, let panel, self.panel === panel else { return }
                guard self.valid(context, panel) else { self.dismiss(); return }
                receive(self, panel, value)
            }
        }
        reads.addOperation(operation)
    }
}
