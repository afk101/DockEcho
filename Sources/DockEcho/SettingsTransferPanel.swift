import AppKit
import Combine
import UniformTypeIdentifiers

/// Owned only by the current, unprotected General page.
@MainActor
final class SettingsTransfer: ObservableObject {
    enum Operation { case export, preview }
    typealias Choose = (Operation, NSWindow, @escaping (URL?) -> Void) -> Void

    @Published private(set) var preview: SettingsImport?
    @Published private(set) var busy = false
    @Published private(set) var message: String?
    @Published private(set) var error: TransferError?

    private let settings: DockEchoSettings
    private weak var window: NSWindow?
    private let choose: Choose
    private var ticket: PresentationRequest?
    private var work: Task<Void, Never>?

    init(settings: DockEchoSettings, window: NSWindow, choose: Choose?) {
        self.settings = settings
        self.window = window
        self.choose = choose ?? Self.chooseFile
    }

    func reset() {
        ticket = nil
        work?.cancel()
        work = nil
        preview?.discard()
        preview = nil
        busy = false
        message = nil
        error = nil
    }

    func start(_ operation: Operation) {
        guard let window, !busy, preview == nil, !settings.privacy.presentationProtected else { return }
        let request = settings.privacy.presentationRequest()
        guard request.isCurrent else { return }
        ticket = request
        busy = true
        message = nil
        error = nil
        choose(operation, window) { [weak self] selection in
            guard let self, self.ticket === request, request.isCurrent, self.work == nil else { return }
            guard let url = selection else { self.reset(); return }
            self.perform(operation, at: url, request: request)
        }
    }

    private func perform(_ operation: Operation, at url: URL, request: PresentationRequest) {
        // Snapshot only after Save was confirmed. Never pass the settings host or
        // live preferences to the reader, nor display a path-bearing system error.
        let source = operation == .export ? SettingsArchive(defaults: settings.controller.defaults) : nil
        work = Task.detached(priority: .userInitiated) { [weak self] in
            let result: Result<SettingsArchive?, TransferError>
            do {
                if let source {
                    try source.writeNew(url)
                    result = .success(nil)
                } else {
                    result = .success(try SettingsArchive.read(url))
                }
            } catch {
                result = .failure(error as? TransferError ?? (source == nil ? .local : .save))
            }
            if !Task.isCancelled { await self?.finish(result, request: request) }
        }
    }

    private func finish(_ result: Result<SettingsArchive?, TransferError>, request: PresentationRequest) {
        guard ticket === request, request.isCurrent else { return }
        work = nil
        ticket = nil
        busy = false
        switch result {
        case .success(.none): message = "已导出通用设置。"
        case .success(.some(let archive)):
            let plan = SettingsImport(archive: archive, settings: settings)
            if plan.differences.isEmpty { message = "文件中的设置与本机相同，无需导入。" }
            else { preview = plan }
        case .failure(let issue): error = issue
        }
    }

    private static func chooseFile(_ operation: Operation, _ window: NSWindow,
                                   _ finish: @escaping (URL?) -> Void) {
        let panel: NSSavePanel
        switch operation {
        case .export:
            panel = NSSavePanel()
            panel.nameFieldStringValue = TransferFormat.fileName
            panel.prompt = "导出"
            panel.message = "请选择本机目录和新文件名。已有文件不会被覆盖。"
        case .preview:
            let open = NSOpenPanel()
            open.canChooseFiles = true
            open.canChooseDirectories = false
            open.allowsMultipleSelection = false
            open.resolvesAliases = false
            open.prompt = "预览"
            open.message = "选择本机的 DockEcho 设置文件。预览不会改动设置。"
            panel = open
        }
        panel.allowedContentTypes = [.json]
        panel.beginSheetModal(for: window) { response in
            finish(response == .OK ? panel.url : nil)
        }
    }
}
