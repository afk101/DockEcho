import AppKit
import Darwin
import XCTest
@testable import DockEcho

final class ProjectMenuTests: XCTestCase {
    private let suite = "DockEcho.ProjectMenu." + UUID().uuidString
    private var defaults: UserDefaults!
    private var root: URL!

    override func setUpWithError() throws {
        _ = NSApplication.shared
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suite)
        try FileManager.default.removeItem(at: root)
    }

    private func app(_ id: String, name: String? = nil) throws -> DockItem {
        let url = root.appendingPathComponent(id + ".app")
        let contents = url.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let info = ["CFBundleName": name ?? (id == ProjectMenuPreference.cursorID ? "Cursor" : id), "CFBundleIdentifier": id, "CFBundlePackageType": "APPL", "CFBundleExecutable": "fixture",
                    "CFBundleShortVersionString": "1.121.0"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        return DockItem(id: id, url: url, name: id, isRunning: false, kind: .app)
    }

    private func folder(_ path: String) throws -> URL {
        let url = root.appendingPathComponent(path, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @MainActor
    func testPresentationRetiresCurrentProjectsAndLatePathErrorAcrossReentry() throws {
        let finder = try app(TrashMenuConstants.finderID)
        let pinned = try folder("固定-731")
        let recent = try folder("最近-731")
        let row = [ProjectBookmarkLayout.finderBookmark: try bookmark(recent)]
        defaults.set(true, forKey: ProjectMenuPreference.pinningKey)
        defaults.set(true, forKey: ProjectMenuPreference.recentPrefix + finder.id)
        defaults.set(true, forKey: LaunchGroupDefaults.enabledKey)
        defaults.set(true, forKey: ToolPreferences.enabledKey)
        let projects = try XCTUnwrap(AppProjects(app: finder, defaults: defaults))
        XCTAssertTrue(projects.pin(pinned))
        let icons = IconsView(frame: NSRect(x: 0, y: 0, width: 180, height: 90))
        icons.defaults = defaults
        var reads = 0, errors = [String]()
        var sent = [(Error?) -> Void]()
        icons.projectHistory = ProjectHistory(home: root, systemMajor: 26) { _, _ in reads += 1; return [row] }
        icons.projectReceiver = ProjectReceiver(open: { _, _, reply in sent.append(reply) },
                                                report: { _, reason in errors.append(reason) })
        icons.configure(items: [finder], settings: DockSettings())
        let right = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: NSPoint(x: 90, y: 35),
            modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        let original = try XCTUnwrap(icons.menu(for: right))
        XCTAssertEqual(original.items.compactMap(\.toolTip), [pinned.path, recent.path])
        let pin = try XCTUnwrap(original.item(withTitle: "从最近使用中固定")?.submenu)
        let unpin = try XCTUnwrap(original.item(withTitle: "取消固定")?.submenu)
        let stale = try XCTUnwrap(unpin.items.first)
        XCTAssertEqual(stale.title, "固定-731")
        original.performActionForItem(at: original.index(of: try XCTUnwrap(original.item(withTitle: "最近-731"))))
        XCTAssertEqual(sent.count, 1)
        let privacy = PreviewPrivacy(defaults: defaults)
        privacy.presentationProtected = true
        XCTAssertTrue(original.items.isEmpty && pin.items.isEmpty && unpin.items.isEmpty)
        XCTAssertTrue(stale.title.isEmpty && stale.toolTip == nil && stale.representedObject == nil && stale.action == nil)
        let safe = try XCTUnwrap(icons.menu(for: right))
        XCTAssertEqual(safe.items.filter { !$0.isSeparatorItem }.map(\.title), [finder.name, "Open", "Show in Finder"])
        XCTAssertEqual(reads, 1)
        XCTAssertTrue(safe.items.compactMap(\.toolTip).isEmpty)
        privacy.presentationProtected = false
        try XCTUnwrap(sent.first)(CocoaError(.fileReadNoSuchFile, userInfo: [NSFilePathErrorKey: recent.path]))
        RunLoop.main.run(until: Date().addingTimeInterval(0.03))
        XCTAssertTrue(errors.isEmpty)
        XCTAssertTrue(original.items.isEmpty && unpin.items.isEmpty && pin.items.isEmpty)
        XCTAssertEqual(reads, 1)
        XCTAssertEqual(projects.pinned.map(\.url.path), [pinned.path])
        let fresh = try XCTUnwrap(icons.menu(for: right))
        XCTAssertEqual(fresh.items.compactMap(\.toolTip), [pinned.path, recent.path])
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(sent.count, 1)
    }

    @MainActor
    func testPinsPersistPerApplicationAndCanBeRemovedWhenOffline() throws {
        // Make the test app portable so its recent projects never come from the login account.
        _ = try folder("code-portable-data")
        let finder = try app("com.apple.finder")
        let code = try app("com.microsoft.VSCode")
        let store = try XCTUnwrap(AppProjects(app: finder, defaults: defaults))
        let first = try folder("A/demo"), second = try folder("B/demo")
        let link = root.appendingPathComponent("Alias", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: first)
        XCTAssertFalse(store.pin(first))
        defaults.set(true, forKey: ProjectMenuPreference.pinningKey)
        XCTAssertTrue(store.pin(first))
        XCTAssertTrue(store.pin(link))
        XCTAssertTrue(store.pin(second))
        XCTAssertFalse(store.pin(URL(string: "https://example.com/")!))
        let icons = IconsView()
        func menu(_ item: DockItem) throws -> NSMenu {
            let menu = NSMenu()
            icons.addRecentProjects(to: menu, for: item, defaults: try XCTUnwrap(UserDefaults(suiteName: suite)),
                                    history: source())
            return menu
        }
        XCTAssertEqual(try menu(finder).items.compactMap(\.toolTip), [first.path, second.path])
        XCTAssertTrue(try menu(code).items.compactMap(\.toolTip).isEmpty)
        let names = try menu(finder).items.prefix(2).map(\.title)
        XCTAssertEqual(names, ["demo — A", "demo — B"])

        try FileManager.default.removeItem(at: first)
        XCTAssertEqual(try menu(finder).items.compactMap(\.toolTip), [second.path])
        let remove = try XCTUnwrap(menu(finder).item(withTitle: "取消固定")?.submenu)
        XCTAssertEqual(remove.items.map(\.title), names)
        remove.performActionForItem(at: 0)
        XCTAssertEqual(store.pinned.map(\.url.path), [second.path])
        defaults.set(false, forKey: ProjectMenuPreference.pinningKey)
        XCTAssertTrue(try menu(finder).items.isEmpty)
        defaults.set(true, forKey: ProjectMenuPreference.pinningKey)
        XCTAssertEqual(try menu(finder).items.compactMap(\.toolTip), [second.path])
    }

    func testRejectsUnusableTypesAndRechecksStoredPins() throws {
        defaults.set(true, forKey: ProjectMenuPreference.pinningKey)
        let finder = try XCTUnwrap(AppProjects(app: app("com.apple.finder"), defaults: defaults))
        let xcode = try XCTUnwrap(AppProjects(app: app("com.apple.dt.Xcode"), defaults: defaults))
        let cursor = try XCTUnwrap(AppProjects(app: app("com.todesktop.230313mzl4w4u92"), defaults: defaults))
        let folder = try folder("Folder")
        let file = root.appendingPathComponent("Fake.xcodeproj")
        try Data().write(to: file)
        XCTAssertFalse(xcode.pin(file))
        XCTAssertFalse(xcode.pin(folder))
        XCTAssertFalse(xcode.pin(try self.folder("Package.swift")))
        XCTAssertFalse(finder.pin(file))
        XCTAssertFalse(cursor.pin(file))
        let workspace = root.appendingPathComponent("Saved.code-workspace")
        try Data("{}".utf8).write(to: workspace)
        XCTAssertTrue(cursor.pin(workspace))
        XCTAssertFalse(cursor.pin(URL(string: "file://example.org" + workspace.path)!))
        XCTAssertFalse(cursor.pin(URL(string: workspace.absoluteString + "?query")!))
        XCTAssertTrue(xcode.pin(try self.folder("Project.xcodeproj")))
        XCTAssertTrue(xcode.pin(try self.folder("Project.xcworkspace")))
        let manifest = root.appendingPathComponent("Folder/Package.swift")
        try Data().write(to: manifest)
        XCTAssertTrue(xcode.pin(manifest))
        XCTAssertEqual(xcode.pinned.count, 3)
        XCTAssertTrue(finder.pin(folder))
        XCTAssertTrue(finder.pin(folder))
        XCTAssertEqual(finder.pinned.count, 1)
        try FileManager.default.removeItem(at: folder)
        try Data().write(to: URL(fileURLWithPath: folder.path, isDirectory: false))
        // A path that changed type stays removable, but must no longer open as a folder.
        let replaced = try XCTUnwrap(finder.pinned.first)
        XCTAssertFalse(replaced.isAvailable)
        finder.unpin(replaced)
        XCTAssertTrue(finder.pinned.isEmpty)
    }
}

extension ProjectMenuTests {
    private func source(_ major: Int = 26) -> ProjectHistory {
        ProjectHistory(home: root, systemMajor: major) { _, _ in
            XCTFail("A disabled or unrelated application must not read Finder preferences")
            return nil
        }
    }

    private func bookmark(_ target: URL) throws -> Data {
        try target.bookmarkData(options: [.minimalBookmark], includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    private func archive(_ file: String, _ body: Any) throws -> URL {
        let documents = try folder("Library/Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.ApplicationRecentDocuments")
        let url = documents.appendingPathComponent(file)
        try NSKeyedArchiver.archivedData(withRootObject: body, requiringSecureCoding: true).write(to: url)
        return url
    }

    func testOnlyAmbiguousParentsGrowAnotherLevel() {
        let projects = ["A/shared/demo", "B/shared/demo", "C/demo", "D/solo"].map {
            ProjectTarget(url: root.appendingPathComponent($0), isFolder: true)
        }
        let names = ProjectTarget.menuTitles(for: projects)
        XCTAssertEqual(projects.compactMap { names[$0.url] }, ["demo — A/shared", "demo — B/shared", "demo — C", "solo"])
    }

    @MainActor
    func testMenuAndPinSubmenuAgreeForFiveHundredDistinctParents() throws {
        let finder = try app(TrashMenuConstants.finderID)
        defaults.set(true, forKey: ProjectMenuPreference.pinningKey)
        defaults.set(true, forKey: ProjectMenuPreference.recentPrefix + finder.id)
        let rows = try (0..<500).map {
            [ProjectBookmarkLayout.finderBookmark: try bookmark(folder("A\($0)/同名项目"))]
        }
        var reads = 0
        let history = ProjectHistory(home: root, systemMajor: 26) { _, _ in reads += 1; return rows }
        let icons = IconsView()
        for count in [0, 10, 100, 500, 500] {
            let expected = (0..<count).reversed().map { "同名项目 — A\($0)" }
            let menu = NSMenu(), previous = reads
            defaults.vsCodeRecentProjectLimit = count
            let start = ProcessInfo.processInfo.systemUptime
            icons.addRecentProjects(to: menu, for: finder, defaults: defaults, history: history)
            let ms = (ProcessInfo.processInfo.systemUptime - start) * 1000
            let pin = menu.item(withTitle: "从最近使用中固定")?.submenu
            XCTAssertEqual(menu.items.prefix(count).map(\.title), expected)
            XCTAssertEqual(pin?.items.map(\.title) ?? [], expected)
            XCTAssertEqual(reads - previous, count == 0 ? 0 : 1)
            print("EVIDENCE menu n=\(count) ms=\(Int(ms)) reads=\(reads - previous) titles=\(expected.count)")
        }
    }

    @MainActor
    func testFinderOnlyReadsEnabledKeyAndPinsWithoutEditingHistory() throws {
        let finder = try app("com.apple.finder")
        let first = try folder("Left/Design Lab"), second = try folder("Right/Design Lab")
        let other = try folder("Third")
        let file = root.appendingPathComponent("plain.txt")
        try Data().write(to: file)
        let foreign = try bookmark(URL(string: "https://example.invalid/demo")!)
        let rows: [Any] = [7, ["name": first.path], ["file-bookmark": "not data"], ["file-bookmark": foreign],
                           ["file-bookmark": try bookmark(file)], ["file-bookmark": try bookmark(first)],
                           ["file-bookmark": try bookmark(first)], ["file-bookmark": try bookmark(second)],
                           ["file-bookmark": try bookmark(other)]]
        var reads = 0
        let history = ProjectHistory(home: root, systemMajor: 26) { key, domain in
            XCTAssertEqual(key, "FXRecentFolders")
            XCTAssertEqual(domain, "com.apple.finder")
            reads += 1
            return rows
        }
        let icons = IconsView()
        func menu() throws -> NSMenu {
            let menu = NSMenu()
            icons.addRecentProjects(to: menu, for: finder, defaults: try XCTUnwrap(UserDefaults(suiteName: suite)),
                                    history: history)
            return menu
        }
        defaults.set(true, forKey: ProjectMenuPreference.recentPrefix + ProjectMenuPreference.xcodeID)
        XCTAssertTrue(try menu().items.isEmpty)
        XCTAssertEqual(reads, 0)
        defaults.set(true, forKey: "projectMenuRecents.com.apple.finder")
        defaults.set(true, forKey: "projectMenuPinning")
        defaults.vsCodeRecentProjectLimit = 2
        let recent = try XCTUnwrap(menu().item(withTitle: "从最近使用中固定")?.submenu)
        XCTAssertEqual(recent.items.map(\.title), ["Design Lab — Right", "Design Lab — Left"])
        XCTAssertEqual(reads, 1)
        recent.performActionForItem(at: 1)
        XCTAssertEqual(try menu().items.compactMap(\.toolTip), [first.path, other.path, second.path])
        XCTAssertEqual(reads, 2)
        defaults.vsCodeRecentProjectLimit = 0
        let pinned = try menu()
        XCTAssertEqual(pinned.items.compactMap(\.toolTip), [first.path])
        XCTAssertNil(pinned.item(withTitle: "从最近使用中固定"))
        try XCTUnwrap(pinned.item(withTitle: "取消固定")?.submenu).performActionForItem(at: 0)
        XCTAssertTrue(try menu().items.compactMap(\.toolTip).isEmpty)
        XCTAssertEqual(reads, 2)
        defaults.vsCodeRecentProjectLimit = 2
        XCTAssertEqual(try menu().items.compactMap(\.toolTip), [second.path, first.path])
        XCTAssertEqual(reads, 3)
        defaults.set(false, forKey: "projectMenuRecents.com.apple.finder")
        XCTAssertTrue(try menu().items.compactMap(\.toolTip).isEmpty)
        XCTAssertEqual(reads, 3)
    }

    @MainActor
    func testCursorAndXcodeReadOnlyTheirArchiveAndSkipItAtZero() throws {
        let cursor = try app("com.todesktop.230313mzl4w4u92")
        let xcode = try app("com.apple.dt.Xcode")
        let dir = try folder("Local Project"), project = try folder("App.xcodeproj")
        let workspace = root.appendingPathComponent("Saved.code-workspace")
        try Data("{}".utf8).write(to: workspace)
        let foreign = try bookmark(URL(string: "https://example.invalid/Remote")!)
        let removed = try folder("Gone")
        let removedBookmark = try bookmark(removed)
        try FileManager.default.removeItem(at: removed)
        let records: [Any] = [1, ["Bookmark": Data([0, 1])], ["Bookmark": foreign], ["Bookmark": removedBookmark],
                              ["Bookmark": try bookmark(workspace)], ["Bookmark": try bookmark(dir)],
                              ["Bookmark": try bookmark(dir)]]
        let cursorFile = try archive("com.todesktop.230313mzl4w4u92.sfl4", ["items": records])
        let xcodeFile = try archive("com.apple.dt.xcode.sfl4", ["items": [["Bookmark": try bookmark(project)],
                                                                         ["Bookmark": try bookmark(dir)]]])
        let original = try [cursorFile, xcodeFile].map { try Data(contentsOf: $0) }
        let icons = IconsView()
        func paths(_ item: DockItem) throws -> [String] {
            let menu = NSMenu()
            icons.addRecentProjects(to: menu, for: item, defaults: try XCTUnwrap(UserDefaults(suiteName: suite)),
                                    history: source())
            return menu.items.compactMap(\.toolTip)
        }
        // A later positive read must update these timestamps, otherwise a zero-read check proves nothing.
        var times = [timeval(tv_sec: 1_000_000, tv_usec: 0), timeval(tv_sec: time(nil), tv_usec: 0)]
        func accessed(_ url: URL) -> Int {
            var metadata = stat()
            XCTAssertEqual(stat(url.path, &metadata), 0)
            return metadata.st_atimespec.tv_sec
        }
        for file in [cursorFile, xcodeFile] { XCTAssertEqual(utimes(file.path, &times), 0) }
        XCTAssertTrue(try paths(cursor).isEmpty)
        XCTAssertTrue(try paths(xcode).isEmpty)
        defaults.set(true, forKey: ProjectMenuPreference.pinningKey)
        let store = try XCTUnwrap(AppProjects(app: xcode, defaults: defaults))
        XCTAssertTrue(store.pin(project))
        defaults.vsCodeRecentProjectLimit = 0
        defaults.set(true, forKey: "projectMenuRecents.com.apple.dt.Xcode")
        defaults.set(true, forKey: "projectMenuRecents.com.todesktop.230313mzl4w4u92")
        XCTAssertEqual(try paths(xcode), [project.path])
        XCTAssertTrue(try paths(cursor).isEmpty)
        XCTAssertEqual(accessed(cursorFile), times[0].tv_sec)
        XCTAssertEqual(accessed(xcodeFile), times[0].tv_sec)
        defaults.vsCodeRecentProjectLimit = 5
        defaults.set(false, forKey: "projectMenuRecents.com.apple.dt.Xcode")
        XCTAssertEqual(try paths(cursor), [dir.path, workspace.path])
        XCTAssertGreaterThan(accessed(cursorFile), times[0].tv_sec)
        XCTAssertEqual(try paths(xcode), [project.path])
        XCTAssertEqual(accessed(xcodeFile), times[0].tv_sec)
        defaults.set(true, forKey: "projectMenuRecents.com.apple.dt.Xcode")
        XCTAssertEqual(try paths(xcode), [project.path])
        XCTAssertGreaterThan(accessed(xcodeFile), times[0].tv_sec)
        store.unpin(try XCTUnwrap(store.pinned.first))
        XCTAssertEqual(try paths(xcode), [project.path])
        XCTAssertEqual(try [cursorFile, xcodeFile].map { try Data(contentsOf: $0) }, original)
    }

    func testOnlyKnownArchiveLayoutsAndNoFallbackToOlderHistory() throws {
        let item = try app("com.apple.dt.Xcode")
        let store = try XCTUnwrap(AppProjects(app: item, defaults: defaults))
        defaults.set(true, forKey: "projectMenuRecents.com.apple.dt.Xcode")
        let project = try folder("App.xcworkspace")
        let data = try bookmark(project)
        let list = ["items": [["Bookmark": data]]]
        func paths(_ major: Int) -> [String] {
            store.recent(excluding: [], history: source(major)).map(\.url.path)
        }
        _ = try archive("com.apple.dt.xcode.sfl2", list)
        _ = try archive("com.apple.dt.xcode.sfl3", list)
        XCTAssertEqual(paths(12), [project.path])
        XCTAssertEqual(paths(14), [project.path])
        XCTAssertTrue(paths(26).isEmpty)
        let file = "com.apple.dt.xcode.sfl4"
        for unknown: Any in [["entries": [["Bookmark": data]]], ["items": ["Bookmark": data]],
                             ["items": [["URL": project.path]]], ["items": []]] as [Any] {
            _ = try archive(file, unknown)
            XCTAssertTrue(paths(26).isEmpty)
        }
        let current = try archive(file, list)
        XCTAssertEqual(paths(26), [project.path])
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: project.path)
        XCTAssertTrue(paths(26).isEmpty)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: project.path)
        XCTAssertEqual(paths(26), [project.path])
        XCTAssertTrue(paths(99).isEmpty)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: current.path)
        XCTAssertTrue(paths(26).isEmpty)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: current.path)
        try Data([0, 1, 2]).write(to: current)
        XCTAssertTrue(paths(26).isEmpty)
        try FileManager.default.removeItem(at: current)
        XCTAssertTrue(paths(26).isEmpty)
    }

    func testDoesNotUseRenamedProductOrAnotherBundleForCursor() throws {
        let renamed = try app(ProjectMenuPreference.cursorID, name: "Another Product")
        XCTAssertNil(AppProjects(app: renamed, defaults: defaults))
        let impostor = DockItem(id: ProjectMenuPreference.xcodeID, url: renamed.url, name: "Xcode",
                                isRunning: false, kind: .app)
        XCTAssertNil(AppProjects(app: impostor, defaults: defaults))
    }
}

extension ProjectMenuTests {
    @MainActor
    func testOpenRefusesAnotherInstallationAtTheOriginalPath() throws {
        let finder = try app(TrashMenuConstants.finderID)
        defaults.set(true, forKey: ProjectMenuPreference.pinningKey)
        let store = try XCTUnwrap(AppProjects(app: finder, defaults: defaults))
        XCTAssertTrue(store.pin(try folder("project")))
        let icons = IconsView(), menu = NSMenu()
        var calls = 0, errors = [String]()
        let receiver = ProjectReceiver(open: { _, _, _ in calls += 1 }, report: { title, _ in errors.append(title) })
        icons.addRecentProjects(to: menu, for: finder, defaults: defaults, history: source(), receiver: receiver)
        try FileManager.default.moveItem(at: finder.url, to: root.appendingPathComponent("previous.app"))
        _ = try app(TrashMenuConstants.finderID)
        menu.performActionForItem(at: 0)
        XCTAssertEqual(calls, 0)
        XCTAssertEqual(errors, ["应用已不可用"])
    }

    @MainActor
    func testOpenRejectsReplacementPermissionLossAndChangedApplication() throws {
        let app = try app("com.apple.finder")
        let target = try folder("selected")
        defaults.set(true, forKey: ProjectMenuPreference.pinningKey)
        XCTAssertTrue(try XCTUnwrap(AppProjects(app: app, defaults: defaults)).pin(target))
        let icons = IconsView()
        var sent = 0, errors: [String] = []
        let receiver = ProjectReceiver(open: { _, _, _ in sent += 1 }, report: { title, _ in errors.append(title) })
        func menu() -> NSMenu {
            let menu = NSMenu()
            icons.addRecentProjects(to: menu, for: app, defaults: defaults, history: source(), receiver: receiver)
            return menu
        }
        let beforeMove = menu()
        try FileManager.default.moveItem(at: target, to: root.appendingPathComponent("moved"))
        _ = try folder("selected")
        beforeMove.performActionForItem(at: 0)
        let beforeDeny = menu()
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: target.path)
        beforeDeny.performActionForItem(at: 0)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: target.path)
        let beforeReplace = menu()
        let plist = app.url.appendingPathComponent("Contents/Info.plist")
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "test.other"], format: .xml, options: 0)
            .write(to: plist)
        beforeReplace.performActionForItem(at: 0)
        XCTAssertEqual(sent, 0)
        XCTAssertEqual(errors, ["项目已不可用", "项目已不可用", "应用已不可用"])
    }
}

extension ProjectMenuTests {
    // Run the receiver directly. Don't register duplicate bundle IDs with LaunchServices or activate an app.
    private func installReceiver(in app: URL) throws {
        let executable = app.appendingPathComponent("Contents/MacOS/fixture")
        try FileManager.default.createDirectory(at: executable.deletingLastPathComponent(), withIntermediateDirectories: true)
        let script = #"""
        #!/bin/sh
        set -eu
        test "$#" -eq 1
        bundle=$(cd "$(/usr/bin/dirname "$0")/../.." && pwd -P)
        /usr/bin/plutil -extract CFBundleIdentifier raw -o - "$bundle/Contents/Info.plist"
        printf '%s\n%s\n' "$bundle" "$1"
        if [ -d "$1" ]; then exec /bin/cat "$1/marker"; else exec /bin/cat "$1"; fi
        """#
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
    }

    private func receive(_ target: URL, in bundle: URL) throws -> [String] {
        guard [target, bundle].allSatisfy({ $0.resolvingSymlinksInPath().path.hasPrefix(root.path + "/") })
        else { throw CocoaError(.fileReadNoPermission) }
        let process = Process(), output = Pipe()
        process.executableURL = bundle.appendingPathComponent("Contents/MacOS/fixture")
        process.arguments = [target.path]
        process.standardOutput = output
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        let bytes = output.fileHandleForReading.readDataToEndOfFile()
        var lines = String(decoding: bytes, as: UTF8.self).components(separatedBy: "\n")
        guard lines.count == 4 else { throw CocoaError(.fileReadCorruptFile) }
        // pwd -P reports /private/var; Foundation spells that same volume as /var.
        lines[1] = URL(fileURLWithPath: lines[1]).standardizedFileURL.path
        return lines
    }

    @MainActor
    func testMenuActionsDeliverBothSameNamedTargetsToEachIsolatedReceiver() throws {
        let icons = IconsView()
        defaults.set(true, forKey: ProjectMenuPreference.pinningKey)
        let targets = [("com.microsoft.VSCode", "Design Lab"), ("com.todesktop.230313mzl4w4u92", "双根.code-workspace"),
                       ("com.apple.dt.Xcode", "Demo.xcodeproj"), ("com.apple.finder", "资料")]
        for (id, name) in targets {
            let item = try app(id)
            try installReceiver(in: item.url)
            let store = try XCTUnwrap(AppProjects(app: item, defaults: defaults))
            defaults.set(true, forKey: ProjectMenuPreference.recentPrefix + id)
            let urls = try ["A", "B"].map { parent -> URL in
                let dir = try folder(id + "/" + parent)
                let isDirectory = !name.hasSuffix(".code-workspace")
                let url = dir.appendingPathComponent(name, isDirectory: isDirectory)
                if isDirectory { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false) }
                try Data((id + "-" + parent).utf8).write(to: isDirectory ? url.appendingPathComponent("marker") : url)
                return url
            }
            XCTAssertTrue(store.pin(urls[0]))
            let second = try bookmark(urls[1])
            if id == VSCodeHistoryLayout.bundleID {
                XCTAssertTrue(store.pin(urls[1]))
            } else if id != TrashMenuConstants.finderID {
                _ = try archive(id.lowercased() + ".sfl4", ["items": [["Bookmark": second]]])
            }
            let history = ProjectHistory(home: root, systemMajor: 26) { _, _ in [["file-bookmark": second]] }
            let menu = NSMenu()
            var receipts: [[String]] = []
            let receiver = ProjectReceiver(open: { target, bundle, complete in
                do {
                    receipts.append(try self.receive(target, in: bundle.url))
                    complete(nil)
                } catch { XCTFail("Synthetic receiver failed: \(error)") }
            }, report: { title, _ in XCTFail(title) })
            icons.addRecentProjects(to: menu, for: item, defaults: try XCTUnwrap(UserDefaults(suiteName: suite)),
                                    history: history, receiver: receiver)
            for parent in ["B", "A"] {
                let index = try XCTUnwrap(menu.items.firstIndex(where: { $0.title == "\(name) — \(parent)" }))
                menu.performActionForItem(at: index)
            }
            XCTAssertEqual(receipts, [[id, item.url.path, urls[1].path, id + "-B"],
                                      [id, item.url.path, urls[0].path, id + "-A"]])
        }
    }
}
