import AppKit
import Carbon.HIToolbox
import XCTest
@testable import DockEcho

final class MenuSearchCatalogTests: XCTestCase {
    func testAllowOnlyRecognizedContainersAndPropagateDisabledParents() {
        for title in ["Window", "打开最近使用", "Open Recent", "私密资料", "Fenêtre", "书签", "Profiles", "图像 2"] {
            XCTAssertFalse(MenuSearchCatalog.admits(title, root: true))
            XCTAssertFalse(MenuSearchCatalog.admits(title, root: false))
        }
        XCTAssertTrue(MenuSearchCatalog.admits("File", root: true))
        XCTAssertTrue(MenuSearchCatalog.admits("导出为…", root: false))
        XCTAssertTrue(MenuSearchCatalog.admits("EXPORT AS...", root: false))
        XCTAssertEqual(MenuSearchCatalog.combined(false, true), false)
        XCTAssertEqual(MenuSearchCatalog.combined(nil, false), false)
        XCTAssertNil(MenuSearchCatalog.combined(true, nil))
        XCTAssertEqual(MenuSearchCatalog.combined(true, true), true)
    }

    func testPublicAXModifiersAndNonPrintingKeysDoNotGuessMissingShortcuts() {
        XCTAssertEqual(MenuCommand.equivalent(character: "e", key: nil, modifiers: 0), "⌘E")
        XCTAssertEqual(MenuCommand.equivalent(character: "e", key: nil, modifiers: 15), "⌃⌥⇧E")
        XCTAssertEqual(MenuCommand.equivalent(character: nil, key: kVK_F5, modifiers: 8), "F5")
        XCTAssertEqual(MenuCommand.equivalent(character: nil, key: kVK_LeftArrow, modifiers: 2), "⌥⌘←")
        XCTAssertNil(MenuCommand.equivalent(character: nil, key: nil, modifiers: 0))
        XCTAssertNil(MenuCommand.equivalent(character: "E", key: nil, modifiers: nil))
        XCTAssertNil(MenuCommand.equivalent(character: "E", key: nil, modifiers: 16))
    }

    func testSelfAndCancelledReadsStopBeforeAnyMenu() {
        XCTAssertEqual(MenuSearchCatalog(pid: getpid(), cancelled: { false }).read(), .unreadable)
        XCTAssertEqual(MenuSearchCatalog(pid: 0, cancelled: { false }).read(), .unreadable)
        XCTAssertEqual(MenuSearchCatalog(pid: 123, cancelled: { true }).read(), .unreadable)
    }

    func testIndependentAppKitMenuReadAndLimits() throws {
        for limited in [false, true] {
            let receiver = try MenuSearchReceiver(limited: limited)
            defer { receiver.finish() }
            let result = MenuSearchCatalog(pid: receiver.pid, cancelled: { false }).read()
            guard case .commands(let rows, let partial) = result else { return XCTFail("Unexpected result \(result)") }
            XCTAssertTrue(partial)
            XCTAssertEqual(rows.count, limited ? MenuSearchLimits.commands : 6)
            XCTAssertTrue(rows.allSatisfy { $0.parents.count < MenuSearchLimits.depth })
            XCTAssertFalse(rows.contains { $0.path.contains("保密") || $0.path.contains("超过深度") || $0.name == "项目97" })
            let exports = rows.filter { $0.matches(["导出"]) }
            XCTAssertEqual(exports.map(\.shortcut), ["⇧⌘E", "⌃⌥E", "⌃⌥⇧⌘P"])
            XCTAssertEqual(exports.map(\.enabled), [true, false, true])
            XCTAssertEqual(exports.prefix(2).map(\.path), ["文件 › 图像 › 导出…", "文件 › 文本 › 导出…"])
            XCTAssertEqual(rows.filter { $0.matches(["文本", "导出"]) }.map(\.name), ["导出…"])
            XCTAssertNil(rows.first { $0.name == "页面设置…" }?.shortcut)
            print("AX 样本：\(rows.count) 条，\(exports.prefix(2).map(\.path))，\(exports.compactMap(\.shortcut))")
        }
    }
}

/// Opt-in only: check.sh builds the fixed, background-only fixture in this checkout.
final class MenuSearchReceiver {
    static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent(".build/menu-search-7658494298")
    private let task = Process(), input = Pipe(), output = Pipe()
    var pid: pid_t { task.processIdentifier }

    init(limited: Bool = false) throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOCKECHO_MENU_AX"] == "1")
        guard AXIsProcessTrusted() else { throw XCTSkip("No existing permission; no prompt requested") }
        task.executableURL = Self.folder.appendingPathComponent("MenuReceiver.app/Contents/MacOS/MenuReceiver")
        task.standardInput = input
        task.standardOutput = output
        task.arguments = limited ? ["--limits"] : []
        try task.run()
        let ready = String(decoding: output.fileHandleForReading.availableData, as: UTF8.self)
        guard ready == "ready=\(pid)\n", task.isRunning,
              let process = NSRunningApplication(processIdentifier: pid),
              process.activationPolicy == .prohibited, !process.isActive else {
            finish()
            throw CocoaError(.executableLoad)
        }
    }

    func finish() {
        input.fileHandleForWriting.closeFile()
        task.waitUntilExit()
        XCTAssertEqual(task.terminationStatus, 0)
        let log = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let events = log.split(separator: "\n")
        let allowed = ["文件", "图像", "文本", "导出", "编辑", "布局", "表格", "排列", "工具", "视图"].map { "PREPARE:" + $0 }
        let unexpected = events.filter { !allowed.contains(String($0)) }
        XCTAssertTrue(unexpected.isEmpty, "Unexpected activity: \(unexpected)")
        print("AX 接收器：动作、菜单跟踪、敏感读取等非预期事件 = \(unexpected.count)，原生预备回调 \(events)")
    }
}
