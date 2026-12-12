import Combine
import Foundation

/// One explicit confirmation, one serial worker. Retained actions cannot submit the same batch twice.
@MainActor final class TrayCopyBatch {
    private let defaults: UserDefaults
    private let publish: TrayCopyJob.Publish
    private var preferences: AnyCancellable?
    private var worker: Task<Void, Never>?
    private var retired = false
    private(set) var jobs = [TrayCopyJob]()
    private(set) var results = [TrayCopyResult]()
    var didChange: (() -> Void)?
    var didFinish: (() -> Void)?
    var running: Bool { worker != nil }
    var stopping: Bool { worker?.isCancelled == true }

    init(defaults: UserDefaults, publish: @escaping TrayCopyJob.Publish = TrayCopyJob.publish) {
        self.defaults = defaults
        self.publish = publish
        preferences = NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification, object: defaults)
            .sink { [weak self] _ in
                if !defaults.canCopyFromTray { self?.retire() }
            }
    }

    deinit { worker?.cancel() }

    func submit(sources: [FileTrayItem], folders: [TrayCopyFolder]) -> Bool {
        guard !retired, jobs.isEmpty, defaults.canCopyFromTray, !sources.isEmpty, !folders.isEmpty,
              let saved = defaults.trayCopyFolders, folders.allSatisfy(saved.contains) else { return false }
        jobs = sources.flatMap { source in folders.map { TrayCopyJob(source: source, folder: $0) } }
        worker = Task.detached(priority: .userInitiated) { [weak self, jobs, defaults, publish] in
            func allowed() -> Bool { !Task.isCancelled && defaults.canCopyFromTray }
            // Preflight every pair before the first write. A failed pair doesn't block other pairs.
            var issues = [TrayCopyIssue?]()
            for job in jobs {
                guard allowed() else { break }
                issues.append(job.preflight())
            }
            for (job, issue) in zip(jobs, issues) {
                guard allowed() else { break }
                let result = issue.map(TrayCopyResult.failed) ?? job.copy(allowed: allowed, publish: publish)
                await self?.receive(result)
            }
            await self?.finish()
        }
        return true
    }

    func cancel() {
        worker?.cancel()
        didChange?()
    }

    /// Dismissal or presentation protection: forget even previously received names and results.
    func retire() {
        retired = true
        worker?.cancel()
        didChange = nil
        jobs.removeAll()
        results.removeAll()
    }

    private func receive(_ result: TrayCopyResult) {
        guard !retired, defaults.canCopyFromTray else { return }
        results.append(result)
        didChange?()
    }

    private func finish() {
        worker = nil
        if !retired && defaults.canCopyFromTray {
            results.append(contentsOf: repeatElement(.cancelled, count: jobs.count - results.count))
            didChange?()
        }
        didFinish?()
    }
}
