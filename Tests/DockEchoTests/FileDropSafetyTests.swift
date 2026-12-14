import AppKit
import XCTest
@testable import DockEcho

final class FileDropSafetyTests: XCTestCase {
    @MainActor func testDropRejectsReplacedManifestAndInstallationBeforeAnyDelivery() throws {
        _ = NSApplication.shared
        let fixtures = ToolApplications()
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { fixtures.clean(); defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: FileTrayConstants.openWithDropKey)
        let url = try fixtures.make("样本")
        let item = DockItem(id: "example.synthetic", url: url, name: "样本", isRunning: false, kind: .app)
        let file = fixtures.root.appendingPathComponent("测试.txt")
        try Data([1, 2]).write(to: file)
        let view = IconsView(frame: NSRect(x: 0, y: 0, width: 300, height: 90))
        view.defaults = defaults
        view.configure(items: [item], settings: DockSettings())
        var deliveries = 0
        view.openDroppedFiles = { _, _ in deliveries += 1 }
        let drag = FileDrag()
        defer { drag.draggingPasteboard.releaseGlobally() }
        drag.draggingLocation = NSPoint(x: view.bounds.midX, y: view.metrics.base / 2)
        XCTAssertTrue(drag.draggingPasteboard.writeObjects([file as NSURL, fixtures.root as NSURL]))

        XCTAssertEqual(view.draggingEntered(drag), .copy)
        _ = try fixtures.make("样本", identifier: "example.changed")
        XCTAssertFalse(AppLaunch.matches(item))
        XCTAssertFalse(view.performDragOperation(drag))
        XCTAssertEqual(deliveries, 0)

        _ = try fixtures.make("样本")
        XCTAssertEqual(view.draggingEntered(drag), .copy)
        try FileManager.default.moveItem(at: url, to: fixtures.root.appendingPathComponent("原版.app"))
        _ = try fixtures.make("样本")
        XCTAssertFalse(view.performDragOperation(drag))
        XCTAssertEqual(deliveries, 0)
        XCTAssertEqual(try Data(contentsOf: file), Data([1, 2]))
    }

    func testWorkspaceRequiresTheExactCallbackAndNeverRetries() throws {
        let fixtures = ToolApplications()
        defer { fixtures.clean() }
        let selected = try fixtures.make("甲/样本")
        let other = try fixtures.make("乙/样本")
        let id = "example.synthetic"
        let target = try XCTUnwrap(ApplicationTarget(DockItem(id: id, url: selected, name: "样本",
                                                               isRunning: false, kind: .app)))
        let replies: [(URL?, String?, Error?)] = [(other, id, nil), (selected, "other", nil),
            (nil, id, nil), (selected, nil, nil), (selected, id, CocoaError(.fileReadNoPermission)), (selected, id, nil)]
        for (path, identifier, error) in replies {
            var calls = 0, completions = 0
            target.open([fixtures.root], submit: { files, app, config, reply in
                calls += 1
                XCTAssertEqual(files, [fixtures.root])
                XCTAssertEqual(app.path, selected.standardizedFileURL.path)
                XCTAssertFalse(config.allowsRunningApplicationSubstitution)
                XCTAssertFalse(config.promptsUserIfNeeded)
                reply(path, identifier, error)
            }) { result in
                completions += 1
                XCTAssertEqual(result == nil, path == selected && identifier == id && error == nil)
            }
            XCTAssertEqual(calls, 1)
            XCTAssertEqual(completions, 1)
        }
    }

    func testTerminalPolicyOnlyAllowsVerifiedDirectories() throws {
        let folder = FileManager.default.temporaryDirectory
        let missing = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        for id in ["com.apple.Terminal", "com.googlecode.iterm2"] {
            XCTAssertFalse(FileDrop.requiresRunConfirmation(appID: id, urls: [folder]))
            XCTAssertTrue(FileDrop.requiresRunConfirmation(appID: id, urls: nil))
            XCTAssertTrue(FileDrop.requiresRunConfirmation(appID: id, urls: [folder, missing]))
            XCTAssertTrue(FileDrop.requiresRunConfirmation(appID: id, urls: [URL(fileURLWithPath: #filePath)]))
        }
    }

    @MainActor func testOnlyTheHighlightedApplicationReceivesTheEntireBatch() throws {
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("测试 副本.txt")
        try "原件".write(to: file, atomically: true, encoding: .utf8)
        let image = folder.appendingPathComponent("图标 原件.svg")
        let svg = #"<svg xmlns="http://www.w3.org/2000/svg"/>"#
        try svg.write(to: image, atomically: true, encoding: .utf8)
        let applications = try ["com.apple.finder", "com.apple.TextEdit"].map { id in
            let url = try XCTUnwrap(NSWorkspace.shared.urlForApplication(withBundleIdentifier: id))
            return DockItem(id: id, url: url, name: id, isRunning: false, kind: .app)
        }
        let view = IconsView(frame: NSRect(x: 0, y: 0, width: 320, height: 110))
        let suite = UUID().uuidString
        view.defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { view.defaults.removePersistentDomain(forName: suite) }
        XCTAssertNil(view.defaults.object(forKey: FileTrayConstants.openWithDropKey))
        view.configure(items: applications, settings: DockSettings())
        var deliveries: [([URL], URL)] = []
        view.openDroppedFiles = { deliveries.append(($0, $1.url)) }
        let drag = FileDrag()
        defer { drag.draggingPasteboard.releaseGlobally() }
        let layout = view.metrics.baseLayout(applications)
        drag.draggingLocation = NSPoint(x: (view.bounds.width - layout.total) / 2 + layout.centers[1],
                                        y: view.metrics.base / 2)
        XCTAssertTrue(drag.draggingPasteboard.writeObjects([image as NSURL, file as NSURL, folder as NSURL]))
        XCTAssertEqual(view.draggingEntered(drag), .copy)
        XCTAssertTrue(view.performDragOperation(drag))
        XCTAssertEqual(deliveries.count, 1)
        XCTAssertEqual(deliveries.first?.0.map(\.path), [image.path, file.path, folder.path])
        XCTAssertEqual(deliveries.first?.1, applications[1].url)
        XCTAssertEqual(try String(contentsOf: image, encoding: .utf8), svg)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "原件")

        XCTAssertEqual(view.draggingEntered(drag), .copy)
        view.configure(items: applications.reversed(), settings: DockSettings())
        XCTAssertFalse(view.performDragOperation(drag))
        XCTAssertEqual(deliveries.count, 1)
    }
}
