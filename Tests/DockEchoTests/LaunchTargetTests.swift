import AppKit
import XCTest
@testable import DockEcho

final class LaunchTargetTests: XCTestCase {
    private let apps = ToolApplications()
    private let files = FileManager.default

    override func tearDown() { apps.clean() }

    func testEachKindRoundTripsAndRequestsOnlyItsExactInstallation() throws {
        let editor = try apps.make("乙/编辑器")
        let workspace = apps.root.appendingPathComponent("设计.code-workspace")
        let file = apps.root.appendingPathComponent("说明.txt")
        let folder = apps.root.appendingPathComponent("参考", isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        try Data("{}".utf8).write(to: workspace)
        try Data("只读".utf8).write(to: file)
        for (kind, url) in [(LaunchTarget.Kind.project, workspace), (.project, folder), (.folder, folder),
                            (.file, file), (.application, editor)] {
            let target = try LaunchTarget(kind, url: url, openWith: editor)
            let saved = try JSONEncoder().encode(target)
            let reopened = try JSONDecoder().decode(LaunchTarget.self, from: saved)
            XCTAssertEqual(target, reopened)
            var calls = 0, replies = 0
            reopened.open(submit: { urls, app, config, reply in
                calls += 1
                XCTAssertEqual(urls.map(\.path), kind == .application ? [] : [url.path])
                XCTAssertEqual(app.path, kind == .folder ? TrashMenuConstants.finderURL.path : editor.path)
                XCTAssertFalse(config.allowsRunningApplicationSubstitution)
                XCTAssertFalse(config.promptsUserIfNeeded)
                XCTAssertTrue(config.arguments.isEmpty)
                XCTAssertNil(config.appleEvent)
                reply(app, kind == .folder ? "com.apple.finder" : "example.synthetic", nil)
            }, completion: { replies += 1; XCTAssertNil($0) })
            XCTAssertEqual(calls, 1)
            XCTAssertEqual(replies, 1)
        }
    }

    func testRejectedSelectionsIncludeRemoteLinksScriptsAndTerminalDelivery() throws {
        let app = try apps.make("应用")
        let terminal = try apps.make("终端", identifier: AppShortcutConstants.terminal)
        let file = apps.root.appendingPathComponent("参考.txt")
        try Data().write(to: file)
        let link = apps.root.appendingPathComponent("链接")
        try files.createSymbolicLink(at: link, withDestinationURL: file)
        for path in ["A.command", "script.sh", "script.scpt", "doc.webloc", "task.workflow", "a.tool"] {
            let script = apps.root.appendingPathComponent(path)
            try Data().write(to: script)
            XCTAssertThrowsError(try LaunchTarget(.file, url: script, openWith: app))
        }
        for url in [app, apps.root, link, URL(string: "https://example.invalid/doc")!,
                    URL(string: "file://elsewhere" + file.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)!)!,
                    URL(string: file.absoluteString + "?other")!] {
            XCTAssertThrowsError(try LaunchTarget(.file, url: url, openWith: app))
        }
        XCTAssertThrowsError(try LaunchTarget(.project, url: file, openWith: app))
        XCTAssertThrowsError(try LaunchTarget(.project, url: app, openWith: app))
        XCTAssertThrowsError(try LaunchTarget(.file, url: file, openWith: terminal))
        XCTAssertThrowsError(try LaunchTarget(.folder, url: file))
        XCTAssertThrowsError(try LaunchTarget(.folder, url: app))
        XCTAssertThrowsError(try LaunchTarget(.file, url: file))
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        XCTAssertThrowsError(try LaunchTarget(.file, url: file, openWith: app))
    }

    func testRejectsReplacedFilesPackagesAndExecutablesBeforeDelivery() throws {
        let app = try apps.make("应用")
        let file = apps.root.appendingPathComponent("参考.txt")
        try Data().write(to: file)
        let target = try LaunchTarget(.file, url: file, openWith: app)
        func rejected(_ item: LaunchTarget, _ issue: LaunchIssue) {
            var results: [LaunchIssue?] = []
            item.open(submit: { _, _, _, _ in XCTFail("Unexpected delivery") }) { results.append($0) }
            XCTAssertEqual(results, [issue])
        }
        try files.moveItem(at: file, to: apps.root.appendingPathComponent("移走"))
        rejected(target, .resource)
        try Data().write(to: file)
        rejected(target, .resource)
        let selected = try LaunchTarget(.application, url: app)
        let binary = app.appendingPathComponent("Contents/MacOS/Sample")
        try files.moveItem(at: binary, to: apps.root.appendingPathComponent("旧程序"))
        _ = try apps.make("应用")
        rejected(selected, .application)
        let replaced = try LaunchTarget(.file, url: file, openWith: app)
        try files.moveItem(at: app, to: apps.root.appendingPathComponent("旧安装.app"))
        _ = try apps.make("应用")
        rejected(replaced, .application)
    }

    func testCallbackRejectsDifferentCopyWrongIDErrorsAndChangeInFlight() throws {
        let first = try apps.make("甲/编辑器")
        let app = try apps.make("乙/编辑器")
        let selected = try LaunchTarget(.application, url: app)
        let id = "example.synthetic"
        let replies: [(URL?, String?, Error?)] = [(first, id, nil), (app, "wrong", nil),
            (nil, id, nil), (app, nil, nil), (app, id, CocoaError(.fileReadNoPermission))]
        for (actual, identifier, error) in replies {
            var calls = 0, results: [LaunchIssue?] = []
            selected.open(submit: { _, url, _, reply in
                calls += 1
                XCTAssertEqual(url.path, app.path)
                reply(actual, identifier, error)
            }) { results.append($0) }
            XCTAssertEqual(calls, 1)
            XCTAssertEqual(results, [.failed])
        }
        var results: [LaunchIssue?] = []
        selected.open(submit: { _, url, _, reply in
            do { _ = try self.apps.make("乙/编辑器", identifier: "replacement") }
            catch { XCTFail("\(error)") }
            reply(url, id, nil)
        }) { results.append($0) }
        XCTAssertEqual(results, [.application])
    }
}
