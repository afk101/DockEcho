import XCTest
@testable import DockEcho

final class FileTrayStoreTests: XCTestCase {
    func testIndependentDefaultsAndFreshReaders() throws {
        let suite = "DockEcho.FileTray." + UUID().uuidString
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        XCTAssertFalse(preferences.fileTrayEnabled)
        XCTAssertTrue(preferences.openFilesOnDrop)
        preferences.set("invalid", forKey: FileTrayConstants.openWithDropKey)
        XCTAssertFalse(preferences.openFilesOnDrop)
        for enabled in [true, false] {
            for open in [false, true] {
                preferences.set(enabled, forKey: "fileTrayEnabled")
                preferences.set(open, forKey: "openFilesOnDrop")
                let reader = try XCTUnwrap(UserDefaults(suiteName: suite))
                XCTAssertEqual(reader.fileTrayEnabled, enabled)
                XCTAssertEqual(reader.openFilesOnDrop, open)
            }
        }
    }

    @MainActor func testBatchesKeepOrderAndNeverAdoptReplacementFilesSilently() throws {
        let store = FileTrayStore()
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let files = try ["第一批", "第二批"].map { folder in
            let directory = root.appendingPathComponent(folder)
            try fm.createDirectory(at: directory, withIntermediateDirectories: false)
            let file = directory.appendingPathComponent("同名 文档.txt")
            try folder.write(to: file, atomically: true, encoding: .utf8)
            return file
        }
        XCTAssertTrue(store.add([files[0]]))
        XCTAssertFalse(store.add([try XCTUnwrap(URL(string: "https://example.invalid/"))]))
        XCTAssertTrue(store.add([files[1], files[0], files[1], root]))
        XCTAssertEqual(store.items.map(\.url.path), (files + [root]).map(\.standardizedFileURL.path))
        XCTAssertEqual(store.dragURLs(at: [0, 2])?.count, 2)
        XCTAssertNil(store.dragURLs(at: []))
        XCTAssertNil(store.dragURLs(at: [3]))

        let moved = root.appendingPathComponent("移走.txt")
        try fm.moveItem(at: files[0], to: moved)
        XCTAssertFalse(store.add([moved, files[0]]))
        XCTAssertEqual(store.items.count, 3)
        XCTAssertNil(store.dragURLs(at: [0, 1]))
        try "新文件".write(to: files[0], atomically: true, encoding: .utf8)
        XCTAssertFalse(store.items[0].isAvailable)
        XCTAssertNil(store.dragURLs(at: [0]))
        XCTAssertTrue(store.add([files[0]]))
        XCTAssertTrue(store.items[0].isAvailable)
        store.remove(at: [0, 2])
        XCTAssertEqual(store.items.map(\.url.path), [files[1].standardizedFileURL.path])
        store.clear()
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertEqual(try (files + [moved]).map { try String(contentsOf: $0, encoding: .utf8) },
                       ["新文件", "第二批", "第一批"])
    }
}
