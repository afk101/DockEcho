import AppKit
import XCTest
@testable import DockEcho

private final class ManagedPreviewDomain: UserDefaults {
    override func set(_ value: Any?, forKey key: String) {
        if key != PreviewDefaults.mode { super.set(value, forKey: key) }
    }
}

@MainActor
final class SettingsImportTests: XCTestCase {
    private let sourceName = "DockEcho.Transfer.Out." + UUID().uuidString
    private let destinationName = "DockEcho.Transfer.In." + UUID().uuidString
    private lazy var source = UserDefaults(suiteName: sourceName)!
    private lazy var destination = UserDefaults(suiteName: destinationName)!

    override func tearDown() {
        UserDefaults(suiteName: sourceName)?.removePersistentDomain(forName: sourceName)
        UserDefaults(suiteName: destinationName)?.removePersistentDomain(forName: destinationName)
    }

    func testTwoDomainsReopenAfterPartialImport() throws {
        _ = NSApplication.shared
        let env = ProcessInfo.processInfo.environment
        let phase = env["DOCKECHO_TRANSFER_PHASE"]
        let id = env["DOCKECHO_TRANSFER_SUITE"].flatMap(UUID.init(uuidString:)) ?? UUID()
        let suite = "DockEcho.Transfer.Reopen." + id.uuidString
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(".build/" + suite + ".json")
        let key = try XCTUnwrap(ShortcutKey(code: 2, flags: [.option, .command]))
        let blocked = try XCTUnwrap(ShortcutKey(code: 17, flags: [.option, .command]))
        let old = try XCTUnwrap(ShortcutKey(code: 8, flags: [.option, .command]))
        if phase != "read" {
            DockAppearance(theme: .dark, opacity: 0.53, cornerRadius: 19, showsWindowCounts: true).save(defaults: source)
            source.set("nextWindow", forKey: "mouseScrollUpAction")
            source.set("maximize", forKey: "mouseMiddleClickAction")
            source.set("list", forKey: "windowPreviewLayout")
            source.set("name", forKey: "folderPreviewSort")
            source.set(0.9, forKey: "dragHoverWindowDelay")
            source.set(try JSONEncoder().encode(ShortcutPreference(key: key, enabled: true)), forKey: "shortcutOpenWindowSearch")
            source.set(try JSONEncoder().encode(ShortcutPreference(key: blocked, enabled: true)), forKey: "shortcutToggleCopies")
            try SettingsArchive(defaults: source).writeNew(url)
            defer { try? FileManager.default.removeItem(at: url) }
            let target = try XCTUnwrap(UserDefaults(suiteName: suite))
            target.set(true, forKey: "windowSearchEnabled")
            target.set("originalScreen", forKey: "mouseMiddleClickAction")
            target.set(["/Users/Mock/Project"], forKey: "launchGroups.v1")
            target.set("ScreenMarker-127", forKey: "displaySettings.LOCAL")
            DockShelfMaterial.solid.save(defaults: target)
            DockShelfBorder.thin.save(defaults: target)
            DockShelfTint(mode: .accent, strength: 23).save(defaults: target)
            DockAppearance(opacity: 0.93, cornerRadius: 3).save(defaults: target)
            let registrar = TestShortcutRegistrar()
            registrar.rejected[blocked] = .conflict
            let shortcuts = DockEchoShortcuts(defaults: target, registrar: registrar, notifications: .init()) { nil }
            shortcuts.start()
            defer { shortcuts.stop() }
            shortcuts.beginRecording(.toggleCopies)
            shortcuts.finishRecording(old)
            let settings = DockEchoSettings.isolated(target, shortcuts: shortcuts)
            let plan = SettingsImport(archive: try SettingsArchive.read(url), settings: settings)
            let before = target.persistentDomain(forName: suite)! as NSDictionary
            var refreshes = 0
            let observer = NotificationCenter.default.publisher(for: DisplayPreferenceConstants.didChange,
                                                               object: target).sink { _ in refreshes += 1 }
            defer { observer.cancel() }
            var folderRefresh = 0
            settings.folders.onChange = { folderRefresh += 1 }
            XCTAssertTrue(plan.selected.isEmpty)
            plan.select(Set(plan.differences.map(\.id)), on: true)
            plan.select(["opacity", "cornerRadius", "mouseMiddleClickAction"], on: false)
            XCTAssertEqual(before, target.persistentDomain(forName: suite)! as NSDictionary)
            plan.confirm()
            let report = try XCTUnwrap(plan.results)
            XCTAssertEqual(report.count, 24)
            XCTAssertEqual(report.values.filter { $0 == .applied }.count, 7)
            XCTAssertEqual(report["shortcutToggleCopies"], .conflict)
            XCTAssertEqual(report["mouseMiddleClickAction"], .notSelected)
            XCTAssertEqual(report["windowPreviewSize"], .unchanged)
            XCTAssertEqual(settings.previews.mode, .list)
            XCTAssertEqual(settings.folders.sort, .name)
            XCTAssertEqual(folderRefresh, 1)
            XCTAssertEqual(refreshes, 1, "one shared plist notification")
            XCTAssertEqual(Set(registrar.callbacks.keys), [old, key])
            plan.confirm()
            XCTAssertEqual(folderRefresh, 1)
            XCTAssertEqual(refreshes, 1)
            XCTAssertTrue(target.synchronize())
            print("Transfer write: 7 applied, 3 unselected, 1 conflict, 13 unchanged; refresh 1/1")
        }
        if phase == "write" { return }
        let reopened = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { reopened.removePersistentDomain(forName: suite) }
        let settings = DockEchoSettings.isolated(reopened)
        let manager = settings.system.shortcuts
        manager.start()
        defer { manager.stop() }
        XCTAssertEqual(DockAppearance.load(defaults: reopened),
                       DockAppearance(theme: .dark, opacity: 0.93, cornerRadius: 3, showsWindowCounts: true))
        XCTAssertEqual(DockShelfMaterial.load(defaults: reopened), .solid)
        XCTAssertEqual(DockShelfBorder.load(defaults: reopened), .thin)
        XCTAssertEqual(DockShelfTint.load(defaults: reopened), DockShelfTint(mode: .accent, strength: 23))
        XCTAssertEqual(MouseGesture.scrollUp.action(in: reopened), .nextWindow)
        XCTAssertEqual(MouseGesture.middleClick.action(in: reopened), .originalScreen)
        XCTAssertEqual(settings.previews.mode, .list)
        XCTAssertEqual(settings.folders.sort, .name)
        XCTAssertEqual(reopened.dragWindowDelay, 0.9)
        XCTAssertEqual(manager.choices[.toggleCopies]?.key, old)
        XCTAssertEqual(manager.choices[.openWindowSearch]?.key, key)
        XCTAssertEqual(reopened.stringArray(forKey: "launchGroups.v1"), ["/Users/Mock/Project"])
        XCTAssertEqual(reopened.string(forKey: "displaySettings.LOCAL"), "ScreenMarker-127")
        print("Transfer reopen: appearance, gestures, windows, files, shortcuts and private sentinels matched")
    }

    func testIdenticalCancelAndStaleFileConfirmationLeaveDestinationAlone() throws {
        _ = NSApplication.shared
        let settings = DockEchoSettings.isolated(destination)
        func preview() -> SettingsImport {
            SettingsImport(archive: SettingsArchive(defaults: source), settings: settings)
        }
        let identical = preview()
        XCTAssertTrue(identical.differences.isEmpty)
        identical.select(["theme", "untrusted"], on: true)
        XCTAssertTrue(identical.selected.isEmpty)
        source.set("maximize", forKey: MouseGesture.activeClick.rawValue)
        DockAppearance(theme: .dark).save(defaults: source)
        let cancelled = preview()
        cancelled.select(["theme"], on: true)
        cancelled.discard()
        cancelled.confirm()
        XCTAssertTrue(cancelled.rows.isEmpty)
        XCTAssertNil(cancelled.results)
        XCTAssertTrue(destination.persistentDomain(forName: destinationName)?.isEmpty ?? true)
        let pending = preview()
        pending.select(["theme", MouseGesture.activeClick.rawValue], on: true)
        let external = try XCTUnwrap(UserDefaults(suiteName: destinationName))
        external.set("nextWindow", forKey: MouseGesture.activeClick.rawValue)
        let previous = external.persistentDomain(forName: destinationName)! as NSDictionary
        pending.confirm()
        XCTAssertEqual(pending.results?["theme"], .stale)
        XCTAssertEqual(pending.results?[MouseGesture.activeClick.rawValue], .stale)
        XCTAssertEqual(previous, destination.persistentDomain(forName: destinationName)! as NSDictionary)
        let retired = preview()
        retired.select(["theme"], on: true)
        settings.privacy.presentationProtected = true
        settings.privacy.presentationProtected = false
        retired.confirm()
        XCTAssertNil(retired.results)
        XCTAssertEqual(DockAppearance.load(defaults: destination), DockAppearance())
    }

    func testDuplicateRequestedKeysAndPartialRegistrationFailureAreReportedSeparately() throws {
        _ = NSApplication.shared
        let registrar = TestShortcutRegistrar()
        let manager = DockEchoShortcuts(defaults: destination, registrar: registrar, notifications: .init()) { nil }
        destination.set(true, forKey: FileTrayConstants.enabledKey)
        destination.set(true, forKey: WindowSearchDefaults.enabled)
        manager.start()
        defer { manager.stop() }
        let key = try XCTUnwrap(ShortcutKey(code: 2, flags: [.option, .command]))
        let other = try XCTUnwrap(ShortcutKey(code: 7, flags: [.control, .shift]))
        registrar.rejected[other] = .unavailable
        for action in ShortcutAction.allCases {
            let choice = ShortcutPreference(key: action == .openWindowSearch ? other : key, enabled: true)
            source.set(try JSONEncoder().encode(choice), forKey: action.rawValue)
        }
        source.set(true, forKey: PreviewDefaults.skipSingle)
        let settings = DockEchoSettings.isolated(destination, shortcuts: manager)
        let plan = SettingsImport(archive: SettingsArchive(defaults: source), settings: settings)
        plan.select(Set(plan.differences.map(\.id)), on: true)
        plan.confirm()
        XCTAssertEqual(plan.results?[ShortcutAction.toggleCopies.rawValue], .conflict)
        XCTAssertEqual(plan.results?[ShortcutAction.openFileTray.rawValue], .conflict)
        XCTAssertEqual(plan.results?[ShortcutAction.openWindowSearch.rawValue], .unavailable)
        XCTAssertEqual(plan.results?[PreviewDefaults.skipSingle], .applied)
        XCTAssertTrue(settings.previews.skipSingle)
        XCTAssertTrue(manager.choices.isEmpty)
        XCTAssertTrue(registrar.callbacks.isEmpty)
        XCTAssertEqual(registrar.attempts, 1)
    }

    func testChangedRawValuesCannotHideBehindTheSameEffectiveDefault() throws {
        _ = NSApplication.shared
        let target = DockEchoSettings.isolated(destination)
        source.set("maximize", forKey: MouseGesture.middleClick.rawValue)
        source.set("title", forKey: PreviewDefaults.sort)
        let plan = SettingsImport(archive: SettingsArchive(defaults: source), settings: target)
        plan.select(Set(plan.differences.map(\.id)), on: true)
        destination.set("futureAction", forKey: MouseGesture.middleClick.rawValue)
        plan.confirm()
        XCTAssertEqual(plan.results?[MouseGesture.middleClick.rawValue], .stale)
        XCTAssertEqual(destination.string(forKey: MouseGesture.middleClick.rawValue), "futureAction")
        XCTAssertEqual(target.previews.sort, .system)
    }

    func testRejectedWindowPreferenceCannotLeakIntoLiveModel() throws {
        _ = NSApplication.shared
        let managed = try XCTUnwrap(ManagedPreviewDomain(suiteName: destinationName))
        let settings = DockEchoSettings.isolated(managed)
        source.set("list", forKey: PreviewDefaults.mode)
        source.set("name", forKey: FolderPreviewDefaults.sort)
        let plan = SettingsImport(archive: SettingsArchive(defaults: source), settings: settings)
        plan.select(Set(plan.differences.map(\.id)), on: true)
        plan.confirm()
        XCTAssertEqual(plan.results?[PreviewDefaults.mode], .failed)
        XCTAssertEqual(plan.results?[FolderPreviewDefaults.sort], .applied)
        XCTAssertEqual(settings.previews.mode, PreviewPreferences(defaults: managed).mode)
        XCTAssertEqual(settings.folders.sort, .name)
    }

    func testFutureLocalAppearanceFieldsAreNotDestroyed() throws {
        _ = NSApplication.shared
        let format: [String: Any] = ["theme": "light", "opacity": 1.0, "showsWindowCounts": false, "future": 1]
        let bytes = try PropertyListSerialization.data(fromPropertyList: format, format: .binary, options: 0)
        destination.set(bytes, forKey: DisplayPreferenceConstants.appearanceKey)
        let plan = SettingsImport(archive: SettingsArchive(defaults: source), settings: .isolated(destination))
        plan.select(["theme"], on: true)
        plan.confirm()
        XCTAssertEqual(plan.results?["theme"], .stale)
        XCTAssertEqual(destination.data(forKey: DisplayPreferenceConstants.appearanceKey), bytes)
    }
}
