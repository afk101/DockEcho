import AppKit
import Carbon.HIToolbox
import XCTest
@testable import DockEcho

extension FolderPreviewTests {
    @MainActor func openFolderBrowser(_ root: URL,
                                   read: @escaping FolderPreviewController.ReadLevel = {
                                       try $0.read(sortedBy: $1, showHidden: $2, previewFiles: $3)
                                   }, perform: @escaping (FolderCommand, URL) -> Bool = { _, _ in
                                       XCTFail("unexpected application handoff"); return false
                                   }, previews: Bool = false, compact: Bool = false, outside: @escaping () -> Bool = { false },
                                   filter: FolderFilterScope? = nil, browse: Bool = true, tray: FileTray? = nil,
                                   checkTrayItem: @escaping FolderPreviewController.CheckTrayItem = { $0.verifiedTrayItem($1) })
        throws -> (FolderPreviewController, FolderPreviewPanel, PreviewPrivacy, HoverTarget) {
        _ = NSApplication.shared
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(tray?.tray.defaults ?? UserDefaults(suiteName: suite))
        if tray == nil { addTeardownBlock { defaults.removePersistentDomain(forName: suite) } }
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let frame = screen.visibleFrame
        let anchor = NSRect(x: compact ? frame.maxX - 312 : frame.midX, y: compact ? frame.midY : frame.minY,
                            width: 42, height: 46)
        let target = HoverTarget(bundleID: root.path, anchor: anchor, screen: screen, orientation: compact ? .left : .bottom)
        let privacy = PreviewPrivacy(defaults: defaults)
        var panel: FolderPreviewPanel?
        let controller = FolderPreviewController(defaults: defaults, privacy: privacy, trayStore: tray?.tray.store,
            checkTrayItem: checkTrayItem, readLevel: read,
            present: { panel = $0 }, perform: perform,
            mouseLocation: {
                outside() ? NSPoint(x: frame.minX, y: frame.maxY) : NSPoint(x: anchor.midX, y: anchor.midY)
            })
        controller.preferences.enabled = true
        if tray != nil {
            defaults.set(true, forKey: FileTrayConstants.enabledKey)
            controller.preferences.showTrayButton = true
        }
        controller.preferences.browseSubfolders = browse
        if let filter {
            controller.preferences.filterScope = filter
            controller.preferences.filterCurrentLevel = true
        }
        controller.preferences.previewFiles = previews
        controller.preferences.sort = .name
        controller.preferences.delay = 0
        controller.hover(.folder(root, target))
        untilFileState("initial level visible") { panel != nil }
        return (controller, try XCTUnwrap(panel), privacy, target)
    }

    @MainActor func testNavigationOnlyReadsOnDemandAndWorksWithoutTakingKeyboardOrEnablingSpace() throws {
        let root = try makePreviewFolder(), child = try newSubfolder("样本", in: root)
        let nested = try newSubfolder("样本", in: child)
        let file = child.appendingPathComponent("同名.txt")
        try Data([1]).write(to: file)
        try Data([2]).write(to: nested.appendingPathComponent("同名.txt"))
        let lock = NSLock()
        var reads = [URL]()
        let (controller, panel, _, target) = try openFolderBrowser(root, read: { location, sort, hidden, previews in
            XCTAssertFalse(Thread.isMainThread)
            XCTAssertFalse(previews || hidden)
            lock.withLock { reads.append(location.url) }
            return try location.read(sortedBy: sort, showHidden: hidden, previewFiles: previews)
        })
        defer { controller.hideNow() }
        let view = panel.content, table = view.table
        func enter(_ url: URL) throws {
            let row = try XCTUnwrap(table.items.firstIndex(of: url))
            let cell = try XCTUnwrap(table.view(atColumn: 0, row: row, makeIfNecessary: true))
            let button = try XCTUnwrap(cell.subviews.compactMap { $0 as? FolderButton }.first {
                !$0.isHidden && $0.toolTip?.hasPrefix("进入") == true
            })
            button.performClick(nil)
            untilFileState("entered \(url.lastPathComponent)") { table.level?.location.url == url }
        }
        XCTAssertNil(view.onPreview)
        XCTAssertFalse(table.ownsKeyboard)
        table.selectVisibleRow()
        try sendFileKey(panel, kVK_RightArrow)
        controller.hover(.folder(root, target))
        RunLoop.main.run(until: Date().addingTimeInterval(0.06))
        XCTAssertEqual(lock.withLock { reads }, [root])
        try enter(child)
        XCTAssertEqual(Set(table.items), [file, nested])
        controller.hover(.folder(root, target))
        XCTAssertEqual(lock.withLock { reads }, [root, child])
        try enter(nested)
        XCTAssertFalse(table.ownsKeyboard)
        XCTAssertEqual(table.items, [nested.appendingPathComponent("同名.txt")])
        let first = try XCTUnwrap(view.subviews.compactMap { $0 as? FolderButton }.first {
            $0.toolTip?.contains("起始文件夹") == true
        })
        first.performClick(nil)
        untilFileState("jump to root") { table.items == [child] }
        XCTAssertEqual(table.selectedRow, 0)
        XCTAssertFalse(table.ownsKeyboard || panel.isKeyWindow || panel.isVisible)
        XCTAssertEqual(lock.withLock { reads }, [root, child, nested, root])
        controller.preferences.browseSubfolders = false
        XCTAssertTrue(table.items.isEmpty)
        controller.hover(.folder(root, target))
        untilFileState("legacy list") { table.items == [child] }
        XCTAssertNil(table.level)
        try focusFolderList(panel)
        try sendFileKey(panel, kVK_RightArrow)
        XCTAssertEqual(table.items, [child])
        XCTAssertEqual(lock.withLock { reads }, [root, child, nested, root])
    }

    @MainActor func testNavigationCancellationBackThenSiblingPrivacySwitchCloseLeaveAndLateReplacement() throws {
        let base = try makePreviewFolder()
        let other = try newSubfolder("另一个图标", in: base)
        let alternate = other.appendingPathComponent("同名.txt")
        try Data([3]).write(to: alternate)
        for reason in ["sibling", "pause", "presentation", "screen", "app", "folder", "leave", "master",
                       "setting", "close", "escape", "wrongLevel", "replacement"] {
            let root = try newSubfolder(reason, in: base)
            let a = try newSubfolder("A", in: root), b = try newSubfolder("B", in: root)
            let stale = a.appendingPathComponent("同名.txt")
            let fresh = b.appendingPathComponent("同名.txt")
            try Data([1]).write(to: stale)
            try Data([2]).write(to: fresh)
            let entered = expectation(description: "child read started: \(reason)")
            let released = expectation(description: "child result released")
            let gate = DispatchSemaphore(value: 0)
            var outside = false
            let (controller, panel, privacy, target) = try openFolderBrowser(root, read: { location, sort, hidden, previews in
                let result = try location.read(sortedBy: sort, showHidden: hidden, previewFiles: previews)
                if location.url == a {
                    entered.fulfill()
                    XCTAssertEqual(gate.wait(timeout: .now() + 4), .success)
                    XCTAssertEqual(Task.isCancelled, !["replacement", "wrongLevel"].contains(reason), reason)
                    released.fulfill()
                    if reason == "wrongLevel" {
                        return try FolderLocation(root: other).read(sortedBy: sort, showHidden: hidden, previewFiles: previews)
                    }
                }
                return result
            }, outside: { outside })
            defer { controller.hideNow() }
            let view = panel.content, table = view.table
            try focusFolderList(panel)
            try sendFileKey(panel, kVK_RightArrow)
            wait(for: [entered], timeout: 2)
            XCTAssertTrue(table.ownsKeyboard && table.items.isEmpty, reason)
            var expected: [URL] = []
            switch reason {
            case "sibling":
                try sendFileKey(panel, kVK_LeftArrow)
                untilFileState("restored parent while old child blocked") { table.items == [a, b] }
                XCTAssertEqual(table.selectedRow, 0)
                try sendFileKey(panel, kVK_DownArrow)
                try sendFileKey(panel, kVK_RightArrow)
                untilFileState("new child finishes first") { table.items == [fresh] }
                expected = [fresh]
            case "pause": privacy.paused = true; privacy.paused = false
            case "presentation":
                privacy.presentationProtected = true
                controller.hover(.folder(root, target))
                privacy.presentationProtected = false
            case "screen":
                let id = ScreenGeometry.displayKey(target.screen)
                privacy.excludeDisplay(id, true)
                privacy.excludeDisplay(id, false)
            case "app": controller.hover(.app(target))
            case "folder":
                controller.hover(.folder(other, target))
                untilFileState("same-named file on a different root") { table.items == [alternate] }
                expected = [alternate]
            case "leave":
                outside = true
                controller.hover(.away)
                untilFileState("panel dismissed") { !table.ownsKeyboard }
            case "master": controller.preferences.enabled = false; controller.preferences.enabled = true
            case "setting": controller.preferences.browseSubfolders = false; controller.preferences.browseSubfolders = true
            case "close": controller.hideNow()
            case "escape": try sendFileKey(panel, kVK_Escape)
            case "wrongLevel": break
            case "replacement":
                try FileManager.default.moveItem(at: root, to: base.appendingPathComponent("原目录"))
                _ = try newSubfolder(reason, in: base)
            default: XCTFail()
            }
            gate.signal()
            wait(for: [released], timeout: 2)
            if reason == "wrongLevel" || reason == "replacement" {
                // 门闩放行后才读错层或复核身份，收起要等后台校验返回主线程。
                untilFileState("核验失败后收起：\(reason)") { !table.ownsKeyboard }
            } else {
                RunLoop.main.run(until: Date().addingTimeInterval(0.06))
            }
            XCTAssertEqual(table.items, expected, reason)
            XCTAssertFalse(table.items.contains(stale), reason)
            if expected.isEmpty {
                XCTAssertNil(table.level)
                XCTAssertFalse(table.ownsKeyboard)
                XCTAssertTrue(view.subviews.compactMap { $0 as? NSTextField }.allSatisfy { $0.toolTip == nil })
                XCTAssertFalse(view.subviews.compactMap { $0 as? FolderButton }.contains {
                    $0.toolTip?.contains(root.lastPathComponent) == true
                })
            }
        }
    }

    @MainActor func testNavigationDeniedReplacedAndEmptyAreDistinctAndRootChangeDismisses() throws {
        let fm = FileManager.default
        let base = try makePreviewFolder(), root = try newSubfolder("根", in: base)
        let child = try newSubfolder("空", in: root)
        let (controller, panel, _, _) = try openFolderBrowser(root)
        defer { controller.hideNow() }
        let view = panel.content, table = view.table
        func message(_ text: String) -> Bool {
            view.subviews.compactMap { $0 as? NSTextField }.contains { !$0.isHidden && $0.stringValue == text }
        }
        try focusFolderList(panel)
        try sendFileKey(panel, kVK_RightArrow)
        untilFileState("empty folder") { message("没有可显示的项目") }
        try sendFileKey(panel, kVK_LeftArrow)
        untilFileState("back from empty") { table.items == [child] }
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: child.path)
        try sendFileKey(panel, kVK_RightArrow)
        untilFileState("unreadable") { message("无法读取此文件夹") }
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: child.path)
        let back = try XCTUnwrap(view.subviews.compactMap { $0 as? FolderButton }.first {
            $0.toolTip?.hasPrefix("返回“") == true
        })
        back.performClick(nil)
        untilFileState("back from unreadable") { table.items == [child] }
        XCTAssertTrue(table.ownsKeyboard)
        XCTAssertEqual(table.selectedRow, 0)
        try fm.moveItem(at: child, to: base.appendingPathComponent("旧"))
        let changed = try newSubfolder("空", in: root)
        try Data([0]).write(to: changed.appendingPathComponent("不能替代.txt"))
        try sendFileKey(panel, kVK_RightArrow)
        untilFileState("do not substitute same name") { message("无法读取此文件夹") }
        XCTAssertTrue(table.items.isEmpty)
        try sendFileKey(panel, kVK_LeftArrow)
        untilFileState("back after replacement") { table.items == [changed] }
        XCTAssertEqual(table.selectedRow, -1)
        try fm.moveItem(at: root, to: base.appendingPathComponent("原根"))
        _ = try newSubfolder("根", in: base)
        untilFileState("root identity changed") { table.items.isEmpty && !table.ownsKeyboard }
    }
}
