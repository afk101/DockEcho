import AppKit
import Carbon.HIToolbox
import XCTest
@testable import DockEcho

/// Enabled only by the local verification script. No running user app is an input.
private final class RecoveryReceiver {
    let task = Process(), input = Pipe(), output = Pipe()
    var pid: pid_t { task.processIdentifier }

    init(outside: Bool = false) throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOCKECHO_RECOVERY_AX"] == "1")
        try XCTSkipUnless(AXIsProcessTrusted(), "Existing AX permission required; no prompt")
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(".build/offscreen-7658814243")
        task.executableURL = directory.appendingPathComponent("Receiver")
        if outside { task.arguments = ["--outside"] }
        task.standardInput = input
        task.standardOutput = output
        try task.run()
        guard read() == "ready=\(pid)" else {
            stop()
            throw CocoaError(.executableLoad)
        }
    }

    private func read() -> String {
        String(decoding: output.fileHandleForReading.availableData, as: UTF8.self).trimmingCharacters(in: .newlines)
    }
    func send(_ command: String) -> String {
        input.fileHandleForWriting.write(Data((command + "\n").utf8))
        return read()
    }
    var writes: [Int] { send("writes").split(separator: "|").compactMap { Int($0) } }
    var frames: [CGRect] { send("frames").components(separatedBy: "|").map(NSRectFromString) }

    func stop() {
        input.fileHandleForWriting.closeFile()
        task.waitUntilExit()
        XCTAssertEqual(task.terminationStatus, 0)
    }
}

@MainActor
final class OffscreenReceiverTests: XCTestCase {
    private func exercise(_ body: (RecoveryHost, RecoveryReceiver, [AXUIElement]) throws -> Void) throws {
        _ = NSApplication.shared
        let physical = MoveDisplay.connected()
        let primary = try XCTUnwrap(physical.first)
        try XCTSkipUnless(primary.frame.width >= 1850 && primary.frame.height >= 930, "Fixture needs 1850 × 930")
        let receiver = try RecoveryReceiver()
        defer { receiver.stop() }
        let process = try XCTUnwrap(NSRunningApplication(processIdentifier: receiver.pid))
        XCTAssertEqual(process.activationPolicy, .prohibited)
        XCTAssertFalse(process.isActive)
        let elements = AX.windows(of: receiver.pid)
        guard elements.count == 10 else { return XCTFail("Current AX members: \(elements.count)") }
        let ids = Set(elements.map(AX.windowID))
        XCTAssertEqual(ids.count, 10)
        XCTAssertFalse(ids.contains(0))
        XCTAssertEqual(Set(elements.compactMap { AX.string($0, kAXTitleAttribute) }), ["同名工作稿"])
        let display = MoveDisplay(id: primary.id, key: "owned", frame: CGRect(x: 0, y: 0, width: 860, height: 920),
                                  visible: CGRect(x: 30, y: 40, width: 800, height: 840))
        print("真实物理屏：", physical.count, primary.frame, "模拟余屏：", display.frame, display.visible)
        let host = RecoveryHost(display)
        defer { host.stop() }
        let app = WindowSearchApp(pid: receiver.pid, bundleID: "org.example.receiver", name: "隔离接收器", process: process)
        let controller = host.controller
        controller.hasAccess = { AXIsProcessTrusted() }
        controller.applications = { [app] }
        // No regular foreground app or ordered window: substitute those two predicates only.
        // Keep the original AX object, process, ID, role, state, frame, setters and readback.
        XCTAssertFalse(controller.catalog.access.current(app))
        let first = MoveTarget(element: elements[0], pid: receiver.pid, windowID: AX.windowID(elements[0]))
        XCTAssertFalse(controller.catalog.access.onDesktop(first))
        controller.catalog.access.current = { $0.pid == receiver.pid && $0.process == process && !process.isTerminated }
        controller.catalog.access.onDesktop = { $0.pid == receiver.pid && ids.contains($0.windowID) }
        host.defaults.set(true, forKey: OffscreenDefaults.enabled)
        XCTAssertEqual(AX.bool(elements[4], kAXMinimizedAttribute), true)
        XCTAssertEqual(AX.bool(elements[5], "AXFullScreen"), true)
        XCTAssertEqual(AX.string(elements[6], kAXSubroleAttribute), kAXDialogSubrole)
        XCTAssertFalse(AX.isSettable(elements[7], kAXSizeAttribute))
        XCTAssertFalse(AX.isSettable(elements[9], kAXPositionAttribute))
        XCTAssertEqual(try XCTUnwrap(AX.frame(elements[2])).intersection(display.frame).width, 1)
        try body(host, receiver, elements)
        XCTAssertFalse(process.isActive)
        XCTAssertFalse(host.reports.contains { $0.isVisible || $0.canBecomeKey || $0.button != nil })
        XCTAssertEqual(MoveDisplay.connected(), physical)
        XCTAssertNil(host.menu.item(withTitle: MoveNoticeLayout.menuTitle))
        XCTAssertEqual(Set(host.defaults.persistentDomain(forName: host.suite)?.keys.map { $0 } ?? [])
            .subtracting([OffscreenDefaults.enabled, OffscreenDefaults.keepSize]), [])
    }

    private func indices(_ panel: OffscreenPanel, _ elements: [AXUIElement]) -> [Int] {
        panel.filtered.compactMap { row in elements.firstIndex { CFEqual($0, row.window.target.element) } }
    }

    func testRealWindowServerMembershipBeyondPhysicalScreen() throws {
        _ = NSApplication.shared
        let physical = MoveDisplay.connected()
        let primary = try XCTUnwrap(physical.first)
        let edge = try XCTUnwrap(physical.map { $0.frame.maxX }.max())
        let receiver = try RecoveryReceiver(outside: true)
        defer { receiver.stop() }
        let app = try XCTUnwrap(NSRunningApplication(processIdentifier: receiver.pid))
        XCTAssertEqual(app.activationPolicy, .prohibited)
        XCTAssertFalse(app.isActive)
        let owner = WindowSearchApp(pid: receiver.pid, bundleID: "org.example.receiver", name: "屏外测试", process: app)
        let element = try XCTUnwrap(AX.windows(of: receiver.pid).first)
        let target = MoveTarget(element: element, pid: receiver.pid, windowID: AX.windowID(element))
        let before = try XCTUnwrap(AX.frame(element))
        XCTAssertEqual(before.minX, edge + 2000)
        var catalog = OffscreenCatalog()
        catalog.access.current = { $0.pid == receiver.pid && $0.process == app && !app.isTerminated }
        // The AX object can arrive before the WindowServer publishes its order.
        // Wait for the fixture only; the product must still reject an unknown row.
        let deadline = Date().addingTimeInterval(1)
        while !catalog.access.onDesktop(target) && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        guard catalog.access.onDesktop(target) else { return XCTFail("Outside fixture was not ordered") }
        let remote = MoveDisplay(id: UInt32.max, key: "virtual",
            frame: CGRect(x: edge + 500, y: 0, width: 860, height: 920),
            visible: CGRect(x: edge + 530, y: 40, width: 800, height: 840))
        let screens = physical + [remote]
        let area = try XCTUnwrap(OffscreenArea(displays: screens, key: remote.key, reservations: []))
        let name = "DockEcho.Recovery.Outside." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let policy = PreviewPrivacyPolicy(rules: PreviewPrivacyRules(defaults), displays: screens.map {
            .init(id: $0.key, name: "屏幕", frame: ScreenGeometry.cocoa(fromQuartz: $0.frame,
                                                                      primaryHeight: primary.frame.height))
        })
        let rows = try XCTUnwrap(catalog.read(owner, in: area, policy: policy, keepSize: true) { false })
        XCTAssertEqual(rows.count, 1)
        let choice = try XCTUnwrap(rows.first)
        XCTAssertTrue(CFEqual(choice.window.target.element, element))
        guard choice.goal.minX > edge + 300 else { return XCTFail("Destination must remain physically offscreen") }
        let result = WindowMover.queue.sync { choice.recover(in: area, using: catalog.access) { true } }
        XCTAssertEqual(result, .moved)
        let after = try XCTUnwrap(AX.frame(element))
        XCTAssertEqual(after, CGRect(x: edge + 705, y: 299, width: 450, height: 320))
        XCTAssertEqual(NSRectFromString(receiver.send("probe")), ScreenGeometry.cocoa(fromQuartz: after))
        XCTAssertTrue(catalog.access.onDesktop(target))
        XCTAssertFalse(app.isActive)
        XCTAssertEqual(MoveDisplay.connected(), physical)
        print("真实 WindowServer 当前桌面：移前移后均通过，完全在物理屏外 AX", before, "→ 模拟目的屏", after)
    }

    func testRealMenuAndAXOnlySecondSameTitleWindowMoves() throws {
        try exercise { host, receiver, elements in
            let before = elements.compactMap(AX.frame)
            let cocoa = receiver.frames
            XCTAssertEqual(cocoa, before.map { ScreenGeometry.cocoa(fromQuartz: $0) })
            let picker = try host.open()
            print("AX 候选下标：", indices(picker, elements), "初始帧：", before)
            guard indices(picker, elements) == [0, 1, 8] else { return XCTFail("Unexpected candidates") }
            XCTAssertEqual(receiver.writes, Array(repeating: 0, count: 10))
            try picker.pressSearchKey(kVK_DownArrow)
            XCTAssertEqual(picker.table.selectedRow, 1)
            try renderRecovery(XCTUnwrap(picker.contentView), "receiver", dark: false)
            try host.choose(picker)
            var expected = before
            expected[1] = CGRect(x: 210, y: floor(459.5 - before[1].height / 2), width: 440, height: before[1].height)
            let actual = elements.compactMap(AX.frame)
            let reported = receiver.frames
            let counts = receiver.writes
            print("AX 同名第二扇：", before[1], "→", actual[1], "Cocoa：", cocoa[1], "→", reported[1], "写入：", counts)
            XCTAssertEqual(actual, expected)
            XCTAssertEqual(reported, expected.map { ScreenGeometry.cocoa(fromQuartz: $0) })
            XCTAssertTrue(counts[1] > 0 && counts.reduce(0, +) == counts[1])
            XCTAssertEqual(host.reports.count, 1)
            let next = try host.open()
            XCTAssertEqual(indices(next, elements), [0, 8])
            try next.pressSearchKey(kVK_Escape)
            XCTAssertEqual(receiver.writes, counts)
        }
    }

    func testManualReturnAndClosedMemberPreventEveryWrite() throws {
        try exercise { host, receiver, elements in
            let manual = try host.open()
            guard indices(manual, elements) == [0, 1, 8] else { return XCTFail("Unexpected candidates") }
            try manual.pressSearchKey(kVK_DownArrow)
            XCTAssertEqual(receiver.send("manual"), "ok")
            let changed = try XCTUnwrap(AX.frame(elements[1]))
            XCTAssertEqual(changed.minX, 100)
            try host.choose(manual)
            XCTAssertEqual(AX.frame(elements[1]), changed)
            let closed = try host.open()
            XCTAssertEqual(indices(closed, elements), [0, 8])
            XCTAssertEqual(receiver.send("close"), "ok")
            XCTAssertFalse(AX.windows(of: receiver.pid).contains { CFEqual($0, elements[0]) })
            try host.choose(closed)
            XCTAssertEqual(host.reports.count, 2)
            let counts = receiver.writes
            XCTAssertEqual(counts, Array(repeating: 0, count: 10))
            print("AX 手动移回、关闭后回车：", changed, "写入：", counts)
        }
    }

    func testRespectKeepSizeThenShrinkOnlyOversizedResizableWindow() throws {
        try exercise { host, receiver, elements in
            host.defaults.set(true, forKey: OffscreenDefaults.keepSize)
            let keep = try host.open()
            XCTAssertEqual(indices(keep, elements), [0, 1])
            host.defaults.set(false, forKey: OffscreenDefaults.keepSize)
            XCTAssertNil(host.controller.panel)
            let picker = try host.open()
            guard indices(picker, elements) == [0, 1, 8] else { return XCTFail("Unexpected candidates") }
            let before = elements.compactMap(AX.frame)
            try picker.pressSearchKey(kVK_DownArrow)
            try picker.pressSearchKey(kVK_DownArrow)
            try host.choose(picker)
            var expected = before
            expected[8] = CGRect(x: 30, y: floor(459.5 - before[8].height / 2), width: 800, height: before[8].height)
            let actual = elements.compactMap(AX.frame)
            let counts = receiver.writes
            print("AX 仅允许缩小时：", before[8], "→", actual[8], "写入：", counts)
            XCTAssertEqual(actual, expected)
            XCTAssertEqual(receiver.frames, expected.map { ScreenGeometry.cocoa(fromQuartz: $0) })
            XCTAssertTrue(counts[8] > 0 && counts.reduce(0, +) == counts[8])
        }
    }

    func testIgnoredPositionIsNotReportedAsSuccess() throws {
        try exercise { host, receiver, elements in
            let picker = try host.open()
            guard indices(picker, elements) == [0, 1, 8] else { return XCTFail("Unexpected candidates") }
            try picker.pressSearchKey(kVK_DownArrow)
            let before = elements.compactMap(AX.frame)
            XCTAssertEqual(receiver.send("refuse"), "ok")
            try host.choose(picker)
            XCTAssertEqual(elements.compactMap(AX.frame), before)
            let notice = try XCTUnwrap(host.reports.first)
            let fields = LaunchGroupUI(window: notice).controls(NSTextField.self)
            XCTAssertTrue(fields.contains { $0.stringValue == "未能确认找回" })
            let counts = receiver.writes
            XCTAssertTrue(counts[1] > 0 && counts.reduce(0, +) == counts[1])
            print("AX 拒绝位置：未能确认找回，帧不变，写入尝试：", counts)
        }
    }
}
