import AppKit
import Carbon.HIToolbox
import XCTest
@testable import DockEcho

@MainActor
final class ProjectQuickPickMenuTests: XCTestCase {
    private let fixtures = ToolApplications()
    private let suite = "DockEcho.QuickPickMenu." + UUID().uuidString
    private lazy var defaults = UserDefaults(suiteName: suite)!
    private lazy var icons = IconsView(frame: NSRect(x: 0, y: 0, width: 180, height: 90))
    private var history = [[String: Data]]()
    private var reads = 0
    private var opened = [URL]()
    private var runningCode = [URL?]()
    private var newWindows = [[String]]()
    private var replyFrom: URL?
    private var errors = [String]()

    override func tearDown() {
        MainActor.assumeIsolated {
            defaults.removePersistentDomain(forName: suite)
            fixtures.clean()
        }
    }

    private func app(_ id: String = TrashMenuConstants.finderID) throws -> DockItem {
        let url = try fixtures.make("Selected/" + id, identifier: id)
        if id == ProjectMenuPreference.cursorID {
            let plist = url.appendingPathComponent("Contents/Info.plist")
            var info = try PropertyListDecoder().decode([String: String].self, from: Data(contentsOf: plist))
            info["CFBundleName"] = ProjectMenuPreference.cursorName
            try PropertyListEncoder().encode(info).write(to: plist)
        }
        return DockItem(id: id, url: url, name: id, isRunning: false, kind: .app)
    }

    private func menu(_ app: DockItem) throws -> NSMenu {
        _ = NSApplication.shared
        icons.defaults = defaults
        icons.projectHistory = ProjectHistory(home: fixtures.root, systemMajor: 26) { [unowned self] _, id in
            XCTAssertEqual(id, app.id)
            reads += 1
            return history
        }
        icons.projectReceiver = ProjectReceiver(open: { [unowned self] url, installation, complete in
            XCTAssertEqual(installation, ApplicationTarget(app))
            opened.append(url)
            complete(nil)
        }, submitNewWindow: { [unowned self] files, bundle, configuration, reply in
            XCTAssertEqual(bundle.path, app.url.resolvingSymlinksInPath().path)
            XCTAssertTrue(files.isEmpty)
            XCTAssertTrue(configuration.createsNewApplicationInstance)
            XCTAssertFalse(configuration.allowsRunningApplicationSubstitution)
            XCTAssertFalse(configuration.promptsUserIfNeeded)
            newWindows.append(configuration.arguments)
            reply(replyFrom ?? bundle, app.id, nil)
        }, codeInstances: { [unowned self] in runningCode },
        report: { [unowned self] title, _ in errors.append(title) })
        icons.configure(items: [app], settings: DockSettings())
        let right = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: NSPoint(x: 90, y: 35),
            modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        return try XCTUnwrap(icons.menu(for: right))
    }

    func testOnlyOptedInSupportedInstallationsOfferLookupEvenWithNoRecents() throws {
        let finder = try app()
        defaults.vsCodeRecentProjectLimit = 0
        XCTAssertNil(try menu(finder).item(withTitle: "查找项目…"))
        defaults.set(true, forKey: "projectQuickPickEnabled")
        for item in [finder, try app(VSCodeHistoryLayout.bundleID), try app(ProjectMenuPreference.cursorID),
                     try app(ProjectMenuPreference.xcodeID)] {
            XCTAssertNotNil(try menu(item).item(withTitle: "查找项目…"))
        }
        XCTAssertNil(try menu(app("example.editor")).item(withTitle: "查找项目…"))
        defaults.set(true, forKey: PreviewPrivacyKeys.presentation)
        XCTAssertNil(try menu(finder).item(withTitle: "查找项目…"))
        XCTAssertEqual(reads, 0)
    }

    private func directory(_ path: String) throws -> URL {
        let dir = fixtures.root.appendingPathComponent(path, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func record(_ url: URL) throws -> [String: Data] {
        [ProjectBookmarkLayout.finderBookmark: try url.bookmarkData(options: .minimalBookmark)]
    }

    private func enable(_ app: DockItem) {
        defaults.set(true, forKey: ProjectQuickPickDefaults.enabled)
        defaults.set(true, forKey: ProjectMenuPreference.pinningKey)
        defaults.set(true, forKey: ProjectMenuPreference.recentPrefix + app.id)
    }

    private func snapshot(_ menu: NSMenu) throws -> ProjectQuickPickSnapshot {
        try XCTUnwrap(menu.item(withTitle: "查找项目…")?.representedObject as? ProjectQuickPickSnapshot)
    }

    private let frame = NSRect(x: 0, y: 0, width: 572, height: 434)

    private func panel(_ snapshot: ProjectQuickPickSnapshot) throws -> ProjectQuickPickPanel {
        let panel = try XCTUnwrap(ProjectQuickPickPanel(frame: frame, snapshot: snapshot))
        XCTAssertTrue(panel.makeFirstResponder(panel.query))
        return panel
    }

    func testSnapshotPinsFirstNoDuplicateOrSecondReadAndZeroKeepsOnlyPins() throws {
        let finder = try app()
        enable(finder)
        let a = try directory("左侧/同名项目"), b = try directory("右侧/同名项目")
        let store = try XCTUnwrap(AppProjects(app: finder, defaults: defaults))
        XCTAssertTrue(store.pin(a))
        history = try [a, b, directory("Excluded")].map(record)
        defaults.vsCodeRecentProjectLimit = 1
        let copy = try menu(finder)
        let source = try snapshot(copy)
        XCTAssertEqual(source.items.map(\.path), [a.path, b.path])
        XCTAssertEqual(source.items.map(\.pinned), [true, false])
        XCTAssertEqual(source.items.map(\.path), copy.items.compactMap(\.toolTip))
        history.removeAll()
        let before = defaults.persistentDomain(forName: suite) as NSDictionary?
        let first = try panel(source)
        try first.typeSearch("右侧 项目")
        let exported = String(decoding: try JSONEncoder().encode(SettingsArchive(defaults: defaults)), as: UTF8.self)
        XCTAssertFalse(exported.contains("同名项目") || exported.contains("右侧") || exported.contains("projectQuickPick"))
        try first.pressSearchKey(kVK_Return)
        XCTAssertEqual(opened, [b])
        XCTAssertEqual(defaults.persistentDomain(forName: suite) as NSDictionary?, before)
        defaults.vsCodeRecentProjectLimit = 0
        XCTAssertNil(ProjectQuickPickPanel(frame: frame, snapshot: source))
        let zero = try panel(snapshot(menu(finder)))
        XCTAssertEqual(zero.table.numberOfRows, 1)
        try zero.pressSearchKey(kVK_Return)
        XCTAssertEqual(opened, [b, a])
        XCTAssertEqual(reads, 1)
        XCTAssertTrue(errors.isEmpty)
    }

    func testFiveHundredRecentNamesKeepOriginalOrderAndExactSelection() throws {
        let finder = try app()
        enable(finder)
        defaults.vsCodeRecentProjectLimit = 500
        let projects = try (0...500).map { try directory("P\($0)/同名项目") }
        history = try projects.map(record)
        let source = try snapshot(menu(finder))
        XCTAssertEqual(source.items.map(\.path), projects.prefix(500).reversed().map(\.path))
        let picker = try panel(source)
        XCTAssertEqual(picker.table.numberOfRows, 500)
        try picker.typeSearch("同名 P500")
        XCTAssertEqual(picker.table.numberOfRows, 0)
        try picker.typeSearch("P499 同名")
        XCTAssertEqual(picker.table.numberOfRows, 1)
        try picker.pressSearchKey(kVK_Return)
        XCTAssertEqual(opened, [projects[499]])
        XCTAssertEqual(reads, 1)
    }

    func testReplacedProjectAndReplacedInstallationCannotReceiveSelection() throws {
        let finder = try app()
        enable(finder)
        let url = try directory("原件")
        XCTAssertTrue(try XCTUnwrap(AppProjects(app: finder, defaults: defaults)).pin(url))
        let source = try snapshot(menu(finder))
        try FileManager.default.moveItem(at: url, to: fixtures.root.appendingPathComponent("已移动"))
        _ = try directory("原件")
        try panel(source).pressSearchKey(kVK_Return)
        let picker = try panel(snapshot(menu(finder)))
        try FileManager.default.moveItem(at: finder.url, to: fixtures.root.appendingPathComponent("Previous.app"))
        _ = try app()
        try picker.pressSearchKey(kVK_Return)
        XCTAssertTrue(opened.isEmpty)
        XCTAssertEqual(errors, ["项目已不可用", "应用已不可用"])
    }

    func testOnlyStableLocalFoldersKeepTheSelectedInstallationAndTwoLiteralArguments() throws {
        let code = try app(VSCodeHistoryLayout.bundleID)
        enable(code)
        defaults.vsCodeRecentProjectLimit = 0
        let pins = try XCTUnwrap(AppProjects(app: code, defaults: defaults))
        let name = "设计 B – 👩🏽‍💻 $(whoami); '&\" * [1] # %"
        let left = try directory("A/" + name), right = try directory("B/" + name)
        let workspace = fixtures.root.appendingPathComponent("双根.code-workspace")
        try Data().write(to: workspace)
        for url in [left, right, workspace] { XCTAssertTrue(pins.pin(url)) }
        let rows = try snapshot(menu(code)).items
        XCTAssertEqual(rows.map(\.path), [left.path, right.path, workspace.path])
        XCTAssertNil(rows.last?.openInNewWindow)
        try XCTUnwrap(rows[1].openInNewWindow)()
        runningCode = [code.url]
        try XCTUnwrap(rows[0].openInNewWindow)()
        rows[1].open()
        XCTAssertEqual(newWindows, [["--new-window", right.path], ["--new-window", left.path]])
        XCTAssertEqual(opened, [right])
        XCTAssertTrue(errors.isEmpty)
        for id in [ProjectMenuPreference.cursorID, TrashMenuConstants.finderID, ProjectMenuPreference.xcodeID] {
            let other = try app(id)
            let project = try directory("Demo.xcodeproj")
            XCTAssertTrue(try XCTUnwrap(AppProjects(app: other, defaults: defaults)).pin(project))
            XCTAssertNil(try XCTUnwrap(snapshot(menu(other)).items.first).openInNewWindow)
        }
        XCTAssertNil(try menu(app("com.microsoft.VSCodeInsiders")).item(withTitle: "查找项目…"))
    }

    func testNewWindowRefusesReplacedDirectoryExecutableOrBundleAndAmbiguousRunningCode() throws {
        let code = try app(VSCodeHistoryLayout.bundleID)
        enable(code)
        let folder = try directory("项目 B")
        XCTAssertTrue(try XCTUnwrap(AppProjects(app: code, defaults: defaults)).pin(folder))
        func request() throws -> @MainActor () -> Void {
            try XCTUnwrap(snapshot(menu(code)).items.first?.openInNewWindow)
        }
        let first = try request()
        let peer = try fixtures.make("Other/Code", identifier: code.id)
        for instances in [[peer], [code.url, peer], [nil]] as [[URL?]] {
            runningCode = instances
            first()
        }
        XCTAssertEqual(errors.count, 3)
        runningCode = []
        try FileManager.default.moveItem(at: folder, to: fixtures.root.appendingPathComponent("旧项目"))
        _ = try directory("项目 B")
        first()
        let second = try request()
        let binary = code.url.appendingPathComponent("Contents/MacOS/Sample")
        try FileManager.default.moveItem(at: binary, to: fixtures.root.appendingPathComponent("旧程序"))
        _ = try app(code.id)
        second()
        let third = try request()
        try FileManager.default.moveItem(at: code.url, to: fixtures.root.appendingPathComponent("旧安装.app"))
        _ = try app(code.id)
        third()
        XCTAssertEqual(errors.suffix(3), ["项目已不可用", "应用已不可用", "应用已不可用"])
        let fourth = try request()
        defaults.set(true, forKey: PreviewPrivacyKeys.presentation)
        fourth()
        XCTAssertEqual(errors.count, 6)
        XCTAssertTrue(newWindows.isEmpty && opened.isEmpty)
    }

    func testNewWindowDoesNotRetryWhenTheWorkspaceReplyNamesAnotherInstallation() throws {
        let code = try app(VSCodeHistoryLayout.bundleID)
        enable(code)
        let folder = try directory("项目 B")
        XCTAssertTrue(try XCTUnwrap(AppProjects(app: code, defaults: defaults)).pin(folder))
        replyFrom = try fixtures.make("Other/Code", identifier: code.id)
        try XCTUnwrap(snapshot(menu(code)).items.first?.openInNewWindow)()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(errors, ["未能用 \(code.name) 打开项目"])
        XCTAssertEqual(newWindows, [["--new-window", folder.path]])
        XCTAssertTrue(opened.isEmpty)
    }

    func testTurningOffNewWindowRetiresCodeActionsButNotOtherLookupsOrPlainReturn() throws {
        let code = try app(VSCodeHistoryLayout.bundleID)
        let finder = try app()
        enable(code)
        let folder = try directory("样例")
        XCTAssertTrue(try XCTUnwrap(AppProjects(app: code, defaults: defaults)).pin(folder))
        let source = try snapshot(menu(code))
        let stale = try panel(source)
        let other = try snapshot(menu(finder))
        let retained = try XCTUnwrap(source.items.first?.openInNewWindow)
        defaults.set(false, forKey: "projectQuickPickNewWindow")
        XCTAssertFalse(source.isCurrent)
        XCTAssertTrue(other.isCurrent)
        XCTAssertEqual(stale.table.numberOfRows, 0)
        retained()
        let fresh = try snapshot(menu(code))
        XCTAssertNil(try XCTUnwrap(fresh.items.first).openInNewWindow)
        try panel(fresh).pressSearchKey(kVK_Return)
        XCTAssertEqual(opened, [folder])
        XCTAssertTrue(newWindows.isEmpty && errors.isEmpty)
        let exported = String(decoding: try JSONEncoder().encode(SettingsArchive(defaults: defaults)), as: UTF8.self)
        XCTAssertFalse(exported.contains("projectQuickPickNewWindow"))
    }

    func testScopeAndPresentationRetireRowsAndCannotReopenOldMenu() throws {
        let finder = try app()
        enable(finder)
        history = [try record(directory("机密目录/画稿"))]
        let original = try panel(snapshot(menu(finder)))
        defaults.set(true, forKey: ProjectQuickPickDefaults.nameOnly)
        XCTAssertEqual(original.table.numberOfRows, 0)
        let copy = try menu(finder)
        let source = try snapshot(copy)
        let picker = try panel(source)
        try picker.typeSearch("机密目录")
        XCTAssertEqual(picker.table.numberOfRows, 0)
        try picker.typeSearch("画稿")
        XCTAssertEqual(picker.table.numberOfRows, 1)
        let cell = try XCTUnwrap(picker.table.view(atColumn: 0, row: 0, makeIfNecessary: true) as? ProjectQuickPickCell)
        let privacy = PreviewPrivacy(defaults: defaults)
        privacy.presentationProtected = true
        XCTAssertTrue(copy.items.isEmpty)
        XCTAssertTrue(picker.query.stringValue.isEmpty && picker.scope.stringValue.isEmpty)
        XCTAssertTrue(cell.parent.stringValue.isEmpty && cell.textField?.stringValue == "")
        XCTAssertNil(cell.toolTip)
        XCTAssertEqual(picker.table.numberOfRows, 0)
        privacy.presentationProtected = false
        XCTAssertNil(ProjectQuickPickPanel(frame: frame, snapshot: source))
        let fresh = try panel(snapshot(menu(finder)))
        XCTAssertEqual(fresh.table.numberOfRows, 1)
        defaults.set(false, forKey: ProjectQuickPickDefaults.enabled)
        XCTAssertEqual(fresh.table.numberOfRows, 0)
        XCTAssertTrue(opened.isEmpty)
    }
}
