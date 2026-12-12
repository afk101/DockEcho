import AppKit
import XCTest
@testable import DockEcho

@MainActor
final class SettingsTransferTests: XCTestCase {
    func testNativeChoiceBoundaryCancelExportNoChangesWarningsAndLateResponses() throws {
        _ = NSApplication.shared
        let f = ShortcutFixture()
        defer { f.cleanUp() }
        let window = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let settings = DockEchoSettings.isolated(f.defaults)
        var requests: [SettingsTransfer.Operation] = []
        var accept: ((URL?) -> Void)?
        let transfer = SettingsTransfer(settings: settings, window: window) { operation, parent, finish in
            XCTAssertTrue(parent === window)
            requests.append(operation)
            accept = finish
        }
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(".build/" + f.suite + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        func wait() {
            let end = Date().addingTimeInterval(3)
            while transfer.busy && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            XCTAssertFalse(transfer.busy)
        }
        transfer.start(.export)
        transfer.start(.preview)
        XCTAssertEqual(requests, [.export])
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        accept?(nil)
        XCTAssertFalse(transfer.busy)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        transfer.start(.export)
        let late = try XCTUnwrap(accept)
        settings.privacy.presentationProtected = true
        transfer.reset()
        transfer.start(.export)
        settings.privacy.presentationProtected = false
        transfer.start(.export)
        late(url)
        XCTAssertEqual(requests.count, 3)
        accept?(nil)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        transfer.start(.export)
        accept?(url)
        wait()
        XCTAssertNotNil(transfer.message)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        transfer.start(.preview)
        accept?(url)
        wait()
        XCTAssertNil(transfer.preview)
        XCTAssertTrue(transfer.message?.contains("相同") == true)
        for (file, warning) in [(#"["DockEcho",2,[["theme","dark"]]]"#, TransferError.version),
                                (#"["DockEcho",1,[["login",true]]]"#, .field), ("broken", .invalid)] {
            try Data(file.utf8).write(to: url)
            transfer.start(.preview)
            accept?(url)
            wait()
            XCTAssertEqual(transfer.error, warning)
            XCTAssertNil(transfer.preview)
        }
        try Data(#"["DockEcho",1,[["theme","dark"]]]"#.utf8).write(to: url)
        transfer.start(.preview)
        accept?(url)
        transfer.reset() // even a queued main-thread completion must not repopulate the view
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        XCTAssertNil(transfer.preview)
        XCTAssertNil(transfer.error)
        XCTAssertEqual(f.defaults.persistentDomain(forName: f.suite) as? [String: Bool],
                       [PreviewPrivacyKeys.presentation: false], "Only the explicit protection toggles may write.")
        XCTAssertFalse(window.isVisible)
    }
}
