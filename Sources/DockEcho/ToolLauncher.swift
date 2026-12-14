import SwiftUI
import UniformTypeIdentifiers

struct PinnedApplication: Codable, Equatable, Identifiable {
    let path: String
    let identifier: String
    let executable: String
    let fileNumber: UInt64

    var id: String { path }
    var url: URL { URL(fileURLWithPath: path, isDirectory: true) }
    var name: String { url.deletingPathExtension().lastPathComponent }
    var isAvailable: Bool { PinnedApplication(selection: url) == self }

    /// Re-read the package instead of using Bundle's cached info or following a moved app by ID.
    init?(selection: URL) {
        guard selection.isFileURL, selection.host?.isEmpty != false else { return nil }
        let root = selection.standardizedFileURL.resolvingSymlinksInPath()
        let contents = root.appendingPathComponent("Contents", isDirectory: true)
        let info = contents.appendingPathComponent("Info.plist")
        guard root.pathExtension.lowercased() == "app",
              info.resolvingSymlinksInPath().path == info.path,
              let data = try? Data(contentsOf: info),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              plist["CFBundlePackageType"] as? String == "APPL",
              let bundle = plist["CFBundleIdentifier"] as? String, !bundle.isEmpty,
              let binary = plist["CFBundleExecutable"] as? String, !binary.isEmpty,
              !binary.contains("/"), binary != ".", binary != ".." else { return nil }
        let target = contents.appendingPathComponent("MacOS", isDirectory: true).appendingPathComponent(binary)
        let files = FileManager.default
        guard target.resolvingSymlinksInPath().path == target.path,
              let attributes = try? files.attributesOfItem(atPath: target.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let inode = attributes[.systemFileNumber] as? NSNumber,
              files.isExecutableFile(atPath: target.path) else { return nil }
        path = root.path
        identifier = bundle
        executable = binary
        fileNumber = inode.uint64Value
    }
}

struct ToolLauncher {
    typealias Open = (URL, NSWorkspace.OpenConfiguration) async throws -> (url: URL?, identifier: String?)
    let open: Open

    init(open: @escaping Open = { url, configuration in
        let app = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        return (app.bundleURL, app.bundleIdentifier)
    }) {
        self.open = open
    }

    static func pins(in data: Data) -> [PinnedApplication] {
        let entries = (try? JSONDecoder().decode([PinnedApplication].self, from: data)) ?? []
        var seen = Set<String>()
        return Array(entries.filter { seen.insert($0.path).inserted }.prefix(LauncherConstants.limit))
    }

    static func adding(_ selection: URL, to data: Data) -> Data? {
        guard let app = PinnedApplication(selection: selection) else { return nil }
        var entries = pins(in: data)
        if let index = entries.firstIndex(where: { $0.path == app.path }) {
            entries[index] = app
        } else if entries.count < LauncherConstants.limit {
            entries.append(app)
        } else { return nil }
        return try? JSONEncoder().encode(entries)
    }

    @MainActor func launch(_ app: PinnedApplication, from data: Data) async -> String? {
        guard Self.pins(in: data).contains(app), app.isAvailable else { return LauncherConstants.unavailable }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.allowsRunningApplicationSubstitution = false
        configuration.promptsUserIfNeeded = false
        do {
            let result = try await open(app.url, configuration)
            guard result.identifier == app.identifier,
                  result.url?.standardizedFileURL.resolvingSymlinksInPath().path == app.path else {
                return "启动结果与所选应用不符。请核对路径后重新添加。"
            }
            return nil
        } catch {
            return "未能打开“\(app.name)”。请检查应用是否可用。"
        }
    }
}

struct LauncherCard: View {
    @AppStorage(ToolPreferences.applicationsKey) private var stored = ToolPreferences.emptyApplications
    @State private var choosing = false
    @State private var selection: PresentationRequest?
    @State private var opening = false
    @State private var message: String?
    var defaults: UserDefaults = .standard
    var editing = false
    var launcher = ToolLauncher()

    var body: some View {
        let apps = ToolLauncher.pins(in: stored)
        SettingsGroup(editing ? "固定的应用" : "应用启动器") {
            if apps.isEmpty {
                Text("添加常用应用，按 ⌘1 至 ⌘9 快速打开。")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, SettingsWindowLayout.rowSpacing)
            }
            ForEach(Array(apps.enumerated()), id: \.element.id) { index, app in
                row(for: app, index: index)
                Divider()
            }
            HStack {
                Button("添加应用…") {
                    selection = PresentationRequest(defaults: defaults)
                    choosing = true
                }
                    .settingsSearchTarget("launcher-pins")
                    .disabled(apps.count >= LauncherConstants.limit)
                Spacer()
                Text("\(apps.count) / \(LauncherConstants.limit)")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(.vertical, SettingsWindowLayout.rowSpacing)
            if let message {
                Text(message)
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, SettingsWindowLayout.rowSpacing)
            }
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.applicationBundle]) { result in
            defer { selection = nil }
            guard selection?.isCurrent == true else { return }
            guard case .success(let url) = result, let updated = ToolLauncher.adding(url, to: stored) else {
                message = "请选择有效的本机应用（.app）。"
                return
            }
            stored = updated
            message = nil
        }
    }

    private func row(for app: PinnedApplication, index: Int) -> some View {
        let available = app.isAvailable
        return HStack {
            if editing {
                title(app, available: available)
                Spacer()
                Button("移除") {
                    let remaining = ToolLauncher.pins(in: stored).filter { $0.id != app.id }
                    if let data = try? JSONEncoder().encode(remaining) { stored = data }
                    message = nil
                }
                .accessibilityLabel("移除 \(app.name)")
            } else {
                Button {
                    opening = true
                    let request = PresentationRequest(defaults: defaults)
                    Task { @MainActor in
                        guard request.isCurrent else { return }
                        let result = await launcher.launch(app, from: stored)
                        guard request.isCurrent else { return }
                        message = result
                        opening = false
                    }
                } label: {
                    HStack {
                        title(app, available: available)
                        Spacer()
                        Text("⌘\(index + 1)").font(.callout).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
                .disabled(!available || opening)
                .accessibilityLabel("打开 \(app.name)")
            }
        }
        .help(app.path)
        .padding(.vertical, SettingsWindowLayout.rowSpacing)
    }

    private func title(_ app: PinnedApplication, available: Bool) -> some View {
        VStack(alignment: .leading, spacing: SettingsWindowLayout.labelGap) {
            Text(app.name).lineLimit(1).truncationMode(.middle)
            if !available {
                Text(LauncherConstants.unavailable).font(.caption).fixedSize(horizontal: false, vertical: true)
            } else if editing {
                Text(app.path).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
        }
    }
}
