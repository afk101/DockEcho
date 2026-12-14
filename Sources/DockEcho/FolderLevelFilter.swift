import Foundation

/// 只持有已核验的一层快照。每次换层都丢弃它，绝不由关键词拼路径或访问文件系统。
@MainActor
final class FolderLevelFilter {
    let items: [URL]
    let scope: FolderFilterScope
    private(set) var query = ""
    private var work: Task<Void, Never>?
    var pending: Bool { work != nil }

    init(items: [URL], scope: FolderFilterScope) {
        self.items = items
        self.scope = scope
    }

    deinit { work?.cancel() }

    func match(_ text: String, show: @escaping @MainActor ([URL]) -> Void) {
        work?.cancel()
        work = nil
        query = text
        let terms = text.split(whereSeparator: \.isWhitespace)
        guard !terms.isEmpty else { show(items); return }
        guard items.count > FolderFilterLimits.immediateItems else {
            show(Self.matches(items, scope, terms))
            return
        }
        work = Task.detached(priority: .userInitiated) { [weak self, items, scope] in
            let rows = Self.matches(items, scope, terms)
            // 等主线程时也可能已离开该层；到达后才取强引用并检查换词取消。
            await MainActor.run { [weak self] in
                guard let self, !Task.isCancelled else { return }
                self.work = nil
                show(rows)
            }
        }
    }

    private nonisolated static func matches(_ items: [URL], _ scope: FolderFilterScope, _ terms: [Substring]) -> [URL] {
        var result: [URL] = []
        for url in items {
            if Task.isCancelled { return [] }
            let name = url.lastPathComponent
            let key = scope == .stem && !url.hasDirectoryPath ? (name as NSString).deletingPathExtension : name
            if terms.allSatisfy({ key.localizedStandardContains($0) }) { result.append(url) }
        }
        return result
    }
}
