import AppKit
import UniformTypeIdentifiers

/// Persist the original installation and document identities, not lookups by name or bundle ID.
struct LaunchTarget: Codable, Equatable {
    enum Kind: String, Codable, CaseIterable {
        case project, folder, file, application

        var title: String {
            switch self {
            case .project: return "项目"
            case .folder: return "访达目录"
            case .file: return "文件"
            case .application: return "应用"
            }
        }
    }

    let kind: Kind
    let application: ApplicationTarget
    private let executable: PinnedApplication?
    var executableFileNumber: UInt64? { executable?.fileNumber }
    private let document: FileTrayItem?
    var url: URL { document?.url ?? application.url }

    /// 浏览时也用固定项的精确安装校验。系统访达是 FNDR，只在副本上接受，不放宽工具集或启动组的添加规则。
    init?(copyApplication url: URL) {
        guard url == TrashMenuConstants.finderURL else {
            guard let target = try? Self(.application, url: url) else { return nil }
            self = target
            return
        }
        let finder = DockItem(id: TrashMenuConstants.finderID, url: url, name: "", isRunning: true, kind: .app)
        guard let target = ApplicationTarget(finder) else { return nil }
        kind = .application
        application = target
        executable = nil
        document = nil
    }

    init(_ kind: Kind, url: URL, openWith app: URL? = nil) throws {
        self.kind = kind
        document = kind == .application ? nil : try Self.localDocument(url, kind: kind)
        let bundle: URL
        let identifier: String
        if kind == .folder {
            // Finder is FNDR, not APPL. It is always the system installation.
            bundle = TrashMenuConstants.finderURL
            identifier = TrashMenuConstants.finderID
            executable = nil
        } else {
            guard let choice = kind == .application ? url : app, AppLaunch.isLocalDirectory(choice),
                  let pin = PinnedApplication(selection: choice),
                  pin.identifier != TrashMenuConstants.finderID,
                  kind == .application || !FileTrayConstants.directoryOnlyAppIDs.contains(pin.identifier.lowercased())
            else { throw LaunchIssue.application }
            bundle = pin.url
            identifier = pin.identifier
            executable = pin
        }
        let item = DockItem(id: identifier, url: bundle, name: bundle.lastPathComponent, isRunning: false, kind: .app)
        guard let target = ApplicationTarget(item) else { throw LaunchIssue.application }
        application = target
    }

    private static func localDocument(_ url: URL, kind: Kind) throws -> FileTrayItem {
        guard url.isFileURL, url.host?.isEmpty != false, url.user == nil, url.password == nil,
              url.port == nil, url.query == nil, url.fragment == nil, url.path.hasPrefix("/"),
              !url.path.utf8.contains(0) else { throw LaunchIssue.unsupported }
        // Avoid cached resource values if the path changed between selection and launch.
        let local = URL(fileURLWithPath: url.path)
        guard let values = try? local.resourceValues(forKeys: [.volumeIsLocalKey, .isDirectoryKey,
                .isPackageKey, .isAliasFileKey, .isExecutableKey, .contentTypeKey]),
              values.volumeIsLocal == true, values.isAliasFile != true,
              let directory = values.isDirectory, let file = FileTrayItem(local),
              ProjectTarget(url: local, isFolder: directory).isAvailable else { throw LaunchIssue.resource }
        let ext = local.pathExtension.lowercased()
        guard !LaunchGroupDefaults.excludedExtensions.contains(ext) else { throw LaunchIssue.unsupported }
        if directory {
            let xcode = ProjectMenuPreference.xcodeExtensions.contains(ext)
            guard kind != .file, ext != ProjectMenuPreference.workspaceExtension,
                  values.isPackage != true || (kind == .project && xcode) else { throw LaunchIssue.unsupported }
        } else {
            let workspace = ext == ProjectMenuPreference.workspaceExtension ||
                local.lastPathComponent == ProjectMenuPreference.packageManifest
            guard kind != .folder, kind != .project || workspace,
                  values.isExecutable == false,
                  !LaunchGroupDefaults.excludedTypes.contains(where: { values.contentType?.conforms(to: $0) == true })
            else { throw LaunchIssue.unsupported }
        }
        return file
    }

    func changingApplication(to app: URL) throws -> Self {
        guard kind == .project || kind == .file else { throw LaunchIssue.unsupported }
        let updated = try LaunchTarget(kind, url: url, openWith: app)
        guard updated.document == document else { throw LaunchIssue.resource }
        return updated
    }

    private func verify() throws {
        let current = try LaunchTarget(kind, url: url, openWith: application.url)
        guard current.document == document else { throw LaunchIssue.resource }
        guard current.application == application, current.executable == executable else { throw LaunchIssue.application }
    }

    func open(submit: ApplicationTarget.Submit, completion: @escaping (LaunchIssue?) -> Void) {
        do { try verify() }
        catch { return completion(error as? LaunchIssue ?? .resource) }
        application.open(document.map { [$0.url] } ?? [], submit: submit) { error in
            guard error == nil else { return completion(.failed) }
            do { try verify(); completion(nil) }
            catch { completion(error as? LaunchIssue ?? .failed) }
        }
    }
}
