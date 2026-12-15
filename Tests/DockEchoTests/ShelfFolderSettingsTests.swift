import SwiftUI
import XCTest
@testable import DockEcho

@MainActor
final class ShelfFolderSettingsTests: XCTestCase {
    private typealias C = ShelfFolderDefaults

    private func editor(_ defaults: UserDefaults, dark: Bool = false, width: CGFloat = 510,
                        choose: @escaping ShelfFolderSettings.Choose = { _ in XCTFail("unexpected picker") }) -> LaunchGroupUI {
        _ = NSApplication.shared
        let host = NSHostingView(rootView: ShelfFolderSettings(pinSets: PinSetStore(defaults: defaults), choose: choose)
            .frame(width: width).padding(SettingsWindowLayout.rowInset)
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, dark ? .dark : .light))
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        panel.contentView = host
        let ui = LaunchGroupUI(window: panel)
        ui.settle()
        return ui
    }

    private func pressSpace(_ button: NSButton, in ui: LaunchGroupUI) throws {
        XCTAssertTrue(ui.window.makeFirstResponder(button))
        XCTAssertTrue(ui.window.firstResponder === button)
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            ui.window.sendEvent(try XCTUnwrap(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [],
                timestamp: 0, windowNumber: ui.window.windowNumber, context: nil, characters: " ",
                charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49)))
        }
        ui.settle()
    }

    func testMissingOrInvalidCopyFlagLeavesExistingFoldersIntactAndOff() throws {
        let f = try TrayCopyFixture()
        let catalog = ShelfFolders(enabled: true, customOnly: true, folders: [try ShelfFolder(f.folder("样稿"))])
        let data = try PropertyListEncoder().encode(catalog)
        var plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        for bad in [nil, "true", 1] as [Any?] {
            plist["copyOnDrop"] = bad
            f.defaults.set(try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0),
                           forKey: C.key)
            XCTAssertEqual(ShelfFolders.load(f.defaults), catalog)
        }
    }

    func testNativeKeyboardAddReorderDisableReopenAndRemoveWithoutTouchingTray() throws {
        let f = try TrayCopyFixture()
        let a = try f.folder("编辑/样稿"), b = try f.folder("排版/样稿")
        var urls = [a, b, a]
        let ui = editor(f.defaults) { $0(urls) }
        defer { ui.window.close() }
        func buttons(_ title: String) -> [NSButton] {
            ui.controls(NSButton.self).filter { $0.title == title }.sorted {
                $0.convert($0.bounds, to: nil).midY > $1.convert($1.bounds, to: nil).midY
            }
        }
        let enable = try XCTUnwrap(buttons(C.enable).first)
        XCTAssertEqual(enable.state, .off)
        XCTAssertTrue(buttons(C.add).isEmpty)
        try pressSpace(enable, in: ui)
        XCTAssertEqual(buttons(C.only).first?.state, .off)
        try ui.click(C.add)
        ui.waitForCopy { buttons("移除").count == 2 }
        func paths() -> [URL]? { ShelfFolders.load(f.defaults)?.folders.map(\.url) }
        XCTAssertEqual(paths(), [a, b])
        XCTAssertEqual(buttons("上移").map(\.isEnabled), [false, true])
        XCTAssertEqual(buttons("下移").map(\.isEnabled), [true, false])
        try pressSpace(XCTUnwrap(buttons("上移").last), in: ui)
        XCTAssertEqual(paths(), [b, a])
        // SwiftUI may keep the old subview order after reordering a ForEach.
        XCTAssertEqual(buttons("下移").map(\.isEnabled), [true, false])
        XCTAssertTrue(buttons("下移").first?.accessibilityLabel()?.contains("排版") == true)
        try pressSpace(XCTUnwrap(buttons("下移").first), in: ui)
        XCTAssertEqual(paths(), [a, b])
        for rejected in [[], [a], [try f.folder("有效"), try f.file()]] {
            urls = rejected
            try ui.click(C.add)
            ui.waitForCopy { buttons(C.add).first?.isEnabled == true }
            XCTAssertEqual(paths(), [a, b])
        }
        try ui.click(C.only)
        try ui.click(C.enable)
        XCTAssertTrue(buttons("移除").isEmpty)
        XCTAssertEqual(paths(), [a, b])
        XCTAssertTrue(f.defaults.synchronize())
        let reopened = try XCTUnwrap(UserDefaults(suiteName: f.suite))
        let next = editor(reopened)
        defer { next.window.close() }
        try next.click(C.enable)
        XCTAssertEqual(ShelfFolders.load(reopened)?.customOnly, true)
        let remove = try XCTUnwrap(next.controls(NSButton.self).first {
            $0.title == "移除" && $0.accessibilityLabel()?.contains("编辑") == true
        })
        try pressSpace(remove, in: next)
        XCTAssertEqual(ShelfFolders.load(reopened)?.folders.map(\.url), [b])
        XCTAssertTrue(FileManager.default.fileExists(atPath: a.path))
        XCTAssertEqual(Set(reopened.persistentDomain(forName: f.suite)?.keys.map { $0 } ?? []), [C.key])
    }

    func testUninterruptedPickerAndActualSettingsPageRespectPresentation() throws {
        let f = try TrayCopyFixture()
        let privateURL = try f.folder("内部资料")
        var reply: (([URL]) -> Void)?
        let ui = editor(f.defaults) { reply = $0 }
        defer { ui.window.close() }
        try ui.click(C.enable)
        try ui.click(C.add)
        let privacy = PreviewPrivacy(defaults: f.defaults)
        privacy.presentationProtected = true
        privacy.presentationProtected = false
        try XCTUnwrap(reply)([privateURL])
        ui.settle()
        XCTAssertEqual(ShelfFolders.load(f.defaults)?.folders, [])
        let current = ShelfFolders(enabled: true, folders: [try ShelfFolder(privateURL)])
        XCTAssertTrue(current.save(replacing: ShelfFolders(enabled: true), in: f.defaults))
        let before = Set(NSApp.windows)
        let settings = DockEchoSettings.isolated(f.defaults, privacy: privacy)
        let owner = DockEchoSettingsWindow(settings: settings)
        defer { withExtendedLifetime(owner) {} }
        let window = try XCTUnwrap(NSApp.windows.first { !before.contains($0) && $0.title == SettingsWindowText.title })
        defer { window.close() }
        let page = LaunchGroupUI(window: window)
        page.settle()
        let sidebar = try XCTUnwrap(page.controls(NSTableView.self).first)
        let row = try XCTUnwrap(SettingsCategory.allCases.firstIndex(of: .files))
        sidebar.selectRowIndexes([row], byExtendingSelection: false)
        page.settle()
        let button = try XCTUnwrap(page.controls(NSButton.self).first { $0.title == C.enable })
        XCTAssertEqual(button.state, .on)
        XCTAssertTrue(page.controls(NSButton.self).contains { $0.title == "移除" })
        privacy.presentationProtected = true
        XCTAssertNil(button.window)
        sidebar.selectRowIndexes([row], byExtendingSelection: false)
        page.settle()
        XCTAssertFalse(page.controls(NSButton.self).contains { $0.title == C.enable || $0.title == "移除" })
        privacy.presentationProtected = false
        page.settle()
        XCTAssertNotEqual(sidebar.selectedRow, row)
        XCTAssertEqual(ShelfFolders.load(f.defaults), current)
    }

    func testLongSameNamesKeepAllActionsWithinCompactAndWideRows() throws {
        let f = try TrayCopyFixture()
        let folders = try ["设计组/交付", "开发组/交付", "法务部/北美分公司与亚太区联合发布 · 终版合同与附件（中英双语）📂"].map {
            try ShelfFolder(f.folder("秋季项目/" + $0))
        }
        let saved = ShelfFolders(enabled: true, folders: folders)
        XCTAssertTrue(saved.save(replacing: ShelfFolders(), in: f.defaults))
        for dark in [false, true] {
            for width: CGFloat in [320, 520] {
                let ui = editor(f.defaults, dark: dark, width: width)
                defer { ui.window.close() }
                let buttons = ui.controls(NSButton.self)
                for title in ["上移", "下移", "移除"] {
                    XCTAssertEqual(buttons.filter { $0.title == title }.count, folders.count)
                }
                XCTAssertEqual(ui.window.contentView?.bounds.width, width + 2 * SettingsWindowLayout.rowInset)
                try ui.capture("shelf-\(Int(width))-\(dark ? "dark" : "light")")
            }
        }
    }
}
