import AppKit
import XCTest
@testable import DockEcho

final class FileDropSafetyTests: XCTestCase {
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
        let applications = try ["com.apple.finder", "com.apple.TextEdit"].map { id in
            let url = try XCTUnwrap(NSWorkspace.shared.urlForApplication(withBundleIdentifier: id))
            return DockItem(id: id, url: url, name: id, isRunning: false, kind: .app)
        }
        let view = IconsView(frame: NSRect(x: 0, y: 0, width: 320, height: 110))
        view.configure(items: applications, settings: DockSettings())
        var deliveries: [([URL], URL)] = []
        view.openDroppedFiles = { deliveries.append(($0, $1)) }
        let drag = FileDrag()
        defer { drag.draggingPasteboard.releaseGlobally() }
        let layout = view.metrics.baseLayout(applications)
        drag.draggingLocation = NSPoint(x: (view.bounds.width - layout.total) / 2 + layout.centers[1],
                                        y: view.metrics.base / 2)
        XCTAssertTrue(drag.draggingPasteboard.writeObjects([file as NSURL, folder as NSURL]))
        XCTAssertEqual(view.draggingEntered(drag), .copy)
        XCTAssertTrue(view.performDragOperation(drag))
        XCTAssertEqual(deliveries.count, 1)
        XCTAssertEqual(deliveries.first?.0.map(\.path), [file.path, folder.path])
        XCTAssertEqual(deliveries.first?.1, applications[1].url)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "原件")

        XCTAssertEqual(view.draggingEntered(drag), .copy)
        view.configure(items: applications.reversed(), settings: DockSettings())
        XCTAssertFalse(view.performDragOperation(drag))
        XCTAssertEqual(deliveries.count, 1)
    }
}
