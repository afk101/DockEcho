import AppKit
import XCTest
@testable import DockEcho

/// Synthetic packages contain only a manifest and an empty file. Nothing here is ever launched.
struct ToolApplications {
    let root: URL

    init(parent: URL = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent(".build")) {
        root = parent.appendingPathComponent("ToolFixtures-\(UUID().uuidString)")
    }

    static var locations: [Self] {
        let temporary = FileManager.default.temporaryDirectory
        // SwiftPM can report /private/var in #filePath while Foundation returns /var.
        let physical = temporary.path.hasPrefix("/var/")
            ? URL(fileURLWithPath: "/private" + temporary.path, isDirectory: true) : temporary
        return [Self(), Self(parent: physical)]
    }

    func make(_ name: String, identifier: String = "example.synthetic", binary: String = "Sample",
              kind: String = "APPL") throws -> URL {
        let app = root.appendingPathComponent(name + ".app", isDirectory: true)
        let contents = app.appendingPathComponent("Contents", isDirectory: true)
        let folder = contents.appendingPathComponent("MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let properties = ["CFBundlePackageType": kind, "CFBundleIdentifier": identifier,
                          "CFBundleExecutable": binary]
        let data = try PropertyListSerialization.data(fromPropertyList: properties, format: .binary, options: 0)
        try data.write(to: contents.appendingPathComponent("Info.plist"), options: .atomic)
        let marker = folder.appendingPathComponent("Sample")
        if !FileManager.default.fileExists(atPath: marker.path) {
            try Data().write(to: marker)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: marker.path)
        }
        return app
    }

    func clean() { try? FileManager.default.removeItem(at: root) }
}

@MainActor
private final class LauncherReceiver {
    var requests: [URL] = []
    var reply: URL?

    func receive(_ url: URL, configuration: NSWorkspace.OpenConfiguration) async throws -> (URL?, String?) {
        requests.append(url)
        XCTAssertFalse(configuration.allowsRunningApplicationSubstitution)
        XCTAssertFalse(configuration.promptsUserIfNeeded)
        XCTAssertEqual(configuration.arguments, [])
        XCTAssertNil(configuration.appleEvent)
        return (reply ?? url, "example.synthetic")
    }
}

final class ToolLauncherTests: XCTestCase {
    @MainActor func testSelectedInstallationPersistsAndIsTheOnlyLaunchTarget() async throws {
        for fixtures in ToolApplications.locations { try await checkLaunch(fixtures) }
    }

    @MainActor private func checkLaunch(_ fixtures: ToolApplications) async throws {
        let suite = "launcher." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite); fixtures.clean() }
        let first = try fixtures.make("甲/画图")
        let second = try fixtures.make("乙/画图")
        let data = try XCTUnwrap(ToolLauncher.adding(second, to: Data()))
        defaults.set(data, forKey: ToolPreferences.applicationsKey)
        let reopened = try XCTUnwrap(UserDefaults(suiteName: suite)?.data(forKey: "toolsPinnedApplications"))
        let app = try XCTUnwrap(ToolLauncher.pins(in: reopened).first)
        let receiver = LauncherReceiver()
        let launcher = ToolLauncher(open: receiver.receive)
        let other = try XCTUnwrap(PinnedApplication(selection: first))
        let refused = await launcher.launch(other, from: reopened)
        XCTAssertNotNil(refused)
        XCTAssertTrue(receiver.requests.isEmpty)
        let result = await launcher.launch(app, from: reopened)
        XCTAssertNil(result)
        let expected = second.standardizedFileURL
        XCTAssertNotEqual(expected, first.standardizedFileURL)
        XCTAssertEqual(receiver.requests.map(\.standardizedFileURL), [expected])
        receiver.reply = first
        let mismatch = await launcher.launch(app, from: reopened)
        XCTAssertTrue(mismatch?.contains("不符") == true)
        XCTAssertEqual(receiver.requests.map(\.standardizedFileURL), [expected, expected])
    }

    @MainActor func testMissingReplacedAndRemovedNeverOpen() async throws {
        let fixtures = ToolApplications()
        defer { fixtures.clean() }
        let choice = try fixtures.make("记事本")
        let data = try XCTUnwrap(ToolLauncher.adding(choice, to: Data()))
        let app = try XCTUnwrap(ToolLauncher.pins(in: data).first)
        let receiver = LauncherReceiver()
        let launcher = ToolLauncher(open: receiver.receive)
        let removed = await launcher.launch(app, from: Data())
        XCTAssertNotNil(removed)
        _ = try fixtures.make("记事本", identifier: "other.app")
        let replaced = await launcher.launch(app, from: data)
        XCTAssertNotNil(replaced)
        _ = try fixtures.make("记事本")
        XCTAssertTrue(app.isAvailable)
        try FileManager.default.moveItem(at: choice, to: fixtures.root.appendingPathComponent("旧版.app"))
        let missing = await launcher.launch(app, from: data)
        XCTAssertNotNil(missing)
        _ = try fixtures.make("记事本")
        let swapped = await launcher.launch(app, from: data)
        XCTAssertNotNil(swapped)
        XCTAssertTrue(receiver.requests.isEmpty)
    }

    func testValidationLimitAndDeduplication() throws {
        let fixtures = ToolApplications()
        defer { fixtures.clean() }
        XCTAssertEqual(ToolLauncher.pins(in: Data("invalid".utf8)), [])
        XCTAssertNil(PinnedApplication(selection: try XCTUnwrap(URL(string: "https://example.invalid/file.app"))))
        XCTAssertNil(PinnedApplication(selection: try fixtures.make("文档", kind: "BNDL")))
        XCTAssertNil(PinnedApplication(selection: try fixtures.make("空", identifier: "")))
        XCTAssertNil(PinnedApplication(selection: try fixtures.make("路径", binary: "../../Sample")))
        var data = Data()
        for index in 1...9 {
            let choice = try fixtures.make("应用\(index)")
            data = try XCTUnwrap(ToolLauncher.adding(choice, to: data))
            data = try XCTUnwrap(ToolLauncher.adding(choice, to: data))
            XCTAssertEqual(ToolLauncher.pins(in: data).count, index)
        }
        XCTAssertNil(ToolLauncher.adding(try fixtures.make("第十个"), to: data))
    }
}
