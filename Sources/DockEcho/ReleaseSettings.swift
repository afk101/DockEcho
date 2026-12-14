import SwiftUI

@MainActor
final class ReleaseSettings: ObservableObject {
    @Published private(set) var checking = false
    @Published private(set) var result: DockEchoRelease?
    @Published private(set) var openFailed = false
    private let lookup: () async -> DockEchoRelease
    private let open: (URL) -> Bool

    init(lookup: @escaping () async -> DockEchoRelease = { await DockEchoRelease.check() },
         open: @escaping (URL) -> Bool = { NSWorkspace.shared.open($0) }) {
        self.lookup = lookup
        self.open = open
    }

    func check() async {
        guard !checking else { return }
        checking = true
        result = nil
        openFailed = false
        result = await lookup()
        checking = false
    }

    func confirmOpen(_ url: URL) {
        guard !checking, url == result?.pageURL else { return }
        openFailed = !open(url)
    }

    var detail: String {
        if checking { return "正在检查 GitHub 上的正式版…" }
        if openFailed { return "未能打开浏览器。请重试。" }
        switch result {
        case nil: return "仅在检查时连接 GitHub，不会自动下载或安装。"
        case .available(let tag): return "有新版本：\(tag)"
        case .upToDate: return "已是最新版本。"
        case .notPublished: return "GitHub 上暂无正式版。"
        case .unavailable: return "无法检查更新。请稍后重试。"
        }
    }
}

@MainActor
struct ReleaseSettingsGroup: View {
    @ObservedObject var updates: ReleaseSettings
    @State private var confirming = false

    var body: some View {
        SettingsGroup("软件更新") {
            SettingsRow("当前版本 \(DockEchoRelease.currentVersion)", detail: updates.detail) {
                Button(updates.checking ? "正在检查…" : "检查更新") {
                    Task { await updates.check() }
                }
                .disabled(updates.checking)
            }
            .settingsSearchTarget("updates")
            if let page = updates.result?.pageURL {
                Divider()
                SettingsRow("GitHub · afk101/DockEcho") {
                    Button("查看发布页…") { confirming = true }
                        .alert("在浏览器中打开 GitHub 发布页？", isPresented: $confirming) {
                            Button("取消", role: .cancel) {}
                            Button("打开") { updates.confirmOpen(page) }
                        } message: {
                            Text(verbatim: page.absoluteString)
                        }
                }
            }
        }
    }
}
