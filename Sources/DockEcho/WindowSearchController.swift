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
    var moveAccess = WindowPairAccess()
    var minimizeAccess = SearchWindowMinimize()
    var windowID = AX.windowID
    var displays = MoveDisplay.connected
    var idle: () -> Bool = { NSEvent.pressedMouseButtons == 0 }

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
        let moveHere = defaults.windowSearchMoveHere
        let minimize = defaults.windowSearchMinimize
        let screens = moveHere || minimize ? displays() : []
        let panel = WindowSearchPanel(frame: frame, frontOnly: frontOnly, destination: context.destination,
                                      moveHere: moveHere, minimize: minimize, locationMode: defaults.windowSearchLocation,
                                      rankMatches: defaults.windowSearchRankMatches,
                                      highlightMatches: defaults.windowSearchHighlightMatches)
        self.panel = panel
        panel.onDismiss = { [weak self] in self?.dismiss() }
        panel.onChoose = { [weak self] in self?.choose($0, context) }
        if moveHere {
            panel.onMove = { [weak self, weak panel] result in
                guard let self, let panel, self.panel === panel else { return }
                self.move(result, in: panel, context: context, screens: screens)
            }
        }
        if minimize {
            panel.onMinimize = { [weak self, weak panel] result in
                guard let self, let panel, self.panel === panel else { return }
                self.minimize(result, in: panel, context: context, screens: screens)
            }
        }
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
        guard let panel else { return }
        if !defaults.windowSearchEnabled || frontOnly != defaults.windowSearchFrontOnly ||
            defaults.windowSearchMoveHere != (panel.onMove != nil) ||
            defaults.windowSearchMinimize != (panel.onMinimize != nil) { dismiss() }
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

    private func canAct(on result: WindowSearchResult, in panel: WindowSearchPanel,
                        context: WindowSearchContext, screens: [MoveDisplay]) -> Bool {
        valid(context, panel) && privacy.rules == PreviewPrivacyRules(defaults) &&
            context.allows(result.app) && displays() == screens && idle()
    }

    private func minimize(_ result: WindowSearchResult, in panel: WindowSearchPanel,
                          context: WindowSearchContext, screens: [MoveDisplay]) {
        let revision = panel.revision
        WindowMover.queue.async { [weak self, weak panel, catalog, minimizeAccess, moveAccess, windowID] in
            minimizeAccess.apply(result, in: context, screens: screens, catalog: catalog,
                                 access: moveAccess, windowID: windowID) { [weak self, weak panel] in
                DispatchQueue.main.sync {
                    guard let self, let panel, self.panel === panel, panel.editingQuery,
                          panel.isMinimizing(result, revision: revision) else { return false }
                    return self.defaults.windowSearchMinimize &&
                        self.canAct(on: result, in: panel, context: context, screens: screens)
                }
            } finish: { [weak self, weak panel] outcome in
                DispatchQueue.main.async { [weak self, weak panel] in
                    guard let self, let panel, self.panel === panel,
                          panel.isMinimizing(result, revision: revision) else { return }
                    guard self.valid(context, panel), self.defaults.windowSearchMinimize,
                          self.privacy.rules == PreviewPrivacyRules(self.defaults), self.displays() == screens
                    else { self.dismiss(); return }
                    panel.finishMinimize(outcome, for: result)
                }
            }
        }
    }

    private func move(_ result: WindowSearchResult, in panel: WindowSearchPanel,
                      context: WindowSearchContext, screens: [MoveDisplay]) {
        guard !result.window.isMinimized else { panel.explain("请先还原窗口"); return }
        guard result.source != context.destination else { panel.explain("窗口已在本屏"); return }
        guard let plan = SearchWindowMove(from: result.source, to: context.destination, displays: screens)
        else { panel.explain("无法确认屏幕"); return }
        let revision = panel.revision
        let request = MoveUndo.current?.request(to: plan.destination.id)
        let record: @MainActor (WindowTransfer, TimeInterval) -> Void = { move, finished in
            request?.completed(move.target, before: move.before, after: move.after, at: finished)
        }

        WindowMover.queue.async { [weak self, weak panel, catalog, moveAccess, windowID] in
            func allowed() -> Bool {
                DispatchQueue.main.sync {
                    guard let self, let panel, self.panel === panel, panel.revision == revision else { return false }
                    return self.defaults.windowSearchMoveHere &&
                        self.canAct(on: result, in: panel, context: context, screens: screens)
                }
            }
            let outcome: Result<WindowTransfer, SearchWindowMove.Failure>
            // Resolve the ID for this AX member only, never during a search or by matching a title.
            if allowed(), catalog.stillPresent(result, in: context) {
                let window = result.window
                let target = MoveTarget(element: window.element, pid: window.pid, windowID: windowID(window.element))
                outcome = plan.apply(PairWindow(owner: result.app, target: target), using: moveAccess, allowed: allowed)
            } else {
                outcome = .failure(.unavailable)
            }
            let finished = ProcessInfo.processInfo.systemUptime
            DispatchQueue.main.async { [weak self, weak panel] in
                if case .success(let move) = outcome { record(move, finished) }
                guard let self, let panel, self.panel === panel, panel.revision == revision else { return }
                guard self.valid(context, panel), self.defaults.windowSearchMoveHere, self.displays() == screens
                else { self.dismiss(); return }
                switch outcome {
                case .success:
                    self.dismiss()
                    self.focus(result.window)
                case .failure(.outside): panel.explain("窗口未完整位于可用区")
                case .failure(.cannotResize): panel.explain("本屏放不下此窗口")
                case .failure(.unavailable): panel.explain("窗口已变或不可移动")
                case .failure(.unconfirmed): panel.explain("未能确认，请检查窗口")
                }
            }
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
