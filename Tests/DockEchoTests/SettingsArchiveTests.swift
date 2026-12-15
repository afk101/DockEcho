import XCTest
@testable import DockEcho

final class SettingsArchiveTests: XCTestCase {
    private let suite = "DockEcho.Transfer.Source." + UUID().uuidString
    private lazy var defaults = UserDefaults(suiteName: suite)!
    // macOS maps temporaryDirectory to /var, a symlink rejected by the production reader.
    private lazy var directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(".build/" + suite)
    private lazy var url = directory.appendingPathComponent("settings.json")

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suite)
        try FileManager.default.removeItem(at: directory)
    }

    func testIndependentWireInventoryAndPrivacyCanaries() throws {
        let path = "/Users/Aster-681/Work/私人项目.code-workspace"
        let privateKeys = ["launchGroups.v1", "pinnedProjects.com.microsoft.VSCode", "vsCodeRecentProjectLimit",
                           "appShortcutBrowserProfilesEnabled", "fileTrayCopyFolders.v1", "copyPinSets.v1",
                           "toolsPinnedApplications", "windowAlias", "displaySettings.SCREEN-681",
                           "excludedPreviewDisplayKeys", "excludedPreviewBundleIDs", "titleOnlyPreviewBundleIDs",
                           "shortcutNotPortable",
                           "Device-681", "loginItem", "permissions", "history.recentlyOpenedPathsList"]
        for key in privateKeys { defaults.set([path, "Profile 681", "SCREEN-681"], forKey: key) }
        defaults.set(false, forKey: "presentationProtection")
        defaults.set(true, forKey: "noScreenCapture")
        DockShelfMaterial.solid.save(defaults: defaults)
        DockShelfBorder.prominent.save(defaults: defaults)
        DockShelfTint(mode: .custom, strength: 21).save(defaults: defaults)
        DockAppearance(theme: .dark, opacity: 0.75, cornerRadius: 18, showsWindowCounts: true).save(defaults: defaults)
        defaults.set("nextWindow", forKey: "mouseScrollDownAction")
        defaults.set(true, forKey: "chooseWindowOnClick")
        defaults.set("title", forKey: "windowPreviewSort")
        defaults.set(true, forKey: "windowPreviewMinimizedLast")
        defaults.set("name", forKey: "folderPreviewSort")
        defaults.set(1.2, forKey: "dragHoverWindowDelay")
        let key = try XCTUnwrap(ShortcutKey(code: 2, flags: [.option, .command]))
        let saved = try JSONEncoder().encode(ShortcutPreference(key: key, enabled: true))
        for name in ["shortcutToggleCopies", "shortcutOpenFileTray", "shortcutOpenWindowSearch",
                     "shortcutEnablePresentationProtection"] {
            defaults.set(saved, forKey: name)
        }
        let original = defaults.persistentDomain(forName: suite)! as NSDictionary
        try SettingsArchive(defaults: defaults).writeNew(url)
        XCTAssertEqual(original, defaults.persistentDomain(forName: suite)! as NSDictionary)
        let bytes = try Data(contentsOf: url)
        let text = String(decoding: bytes, as: UTF8.self)
        for canary in privateKeys + ["Aster-681", "私人项目", "681", "Profile", "noScreenCapture", "presentationProtection", "chooseWindowOnClick",
                                     "dockShelfMaterial", "solid", "dockShelfTint", "custom", "dockShelfBorder", "prominent"] {
            XCTAssertFalse(text.contains(canary), canary)
        }
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [Any])
        XCTAssertEqual(root.count, 3)
        XCTAssertEqual(root[0] as? String, "DockEcho")
        XCTAssertEqual(root[1] as? Int, 1)
        let rows = try XCTUnwrap(root[2] as? [[Any]])
        let expected = ["theme", "opacity", "cornerRadius", "showsWindowCounts", "mouseClickAction",
                        "mouseActiveClickAction", "mouseDoubleClickAction", "mouseMiddleClickAction",
                        "mouseOptionClickAction", "mouseCommandClickAction", "mouseScrollUpAction",
                        "mouseScrollDownAction", "windowPreviewDelay", "windowPreviewSkipSingle",
                        "windowPreviewLayout", "windowPreviewSize", "windowPreviewSort", "windowPreviewOriginalFirst",
                        "windowPreviewSelectedSide", "folderPreviewDelay", "folderPreviewSort", "dragHoverWindowDelay",
                        "shortcutToggleCopies", "shortcutOpenFileTray", "shortcutOpenWindowSearch"]
        XCTAssertEqual(rows.map { $0.first as? String }, expected)
        XCTAssertTrue(rows.prefix(22).allSatisfy { $0.count == 2 })
        XCTAssertEqual(rows[0][1] as? String, "dark")
        XCTAssertEqual(rows[11][1] as? String, "nextWindow")
        XCTAssertEqual(rows[20][1] as? String, "name")
        for row in rows.suffix(3) {
            XCTAssertEqual(row.dropFirst().map { $0 as? NSNumber }, [2, 2304, true])
        }
        XCTAssertEqual(try SettingsArchive.read(url).items, PortableSetting.snapshot(defaults))
    }

    func testDefaultExportHasAutomaticRadiusAndNoShortcutDeletionOrOpaqueData() throws {
        defaults.set(Data("Private".utf8), forKey: "shortcutToggleCopies")
        try SettingsArchive(defaults: defaults).writeNew(url)
        let items = try SettingsArchive.read(url).items
        XCTAssertEqual(items.count, 22)
        XCTAssertTrue(items.contains(.radius(nil)))
        XCTAssertTrue(items.contains(.gesture(.click, .activate)))
        XCTAssertTrue(items.contains(.folderDelay(0.3)))
    }

    func testRejectsMalformedNewAndMixedSensitiveFiles() throws {
        let invalidRows = [#"["opacity",1.01]"#, #"["opacity",true]"#, #"["opacity","0"]"#,
                           #"["cornerRadius",-1]"#, #"["cornerRadius",37]"#, #"["cornerRadius"]"#,
                           #"["showsWindowCounts",1]"#, #"["theme","red"]"#, #"["mouseClickAction","shell"]"#,
                           #"["noScreenCapture",false]"#, #"["dockShelfMaterial","solid"]"#, #"["dockShelfTint","accent"]"#,
                           #"["dockShelfBorder","thin"]"#, #"["titleOnlyPreviewBundleIDs",[]]"#,
                           #"["folderPreviewSort","path"]"#, #"["windowPreviewSize",220.5]"#,
                           #"["windowPreviewDelay",0.31]"#, #"["dragHoverWindowDelay",0]"#,
                           #"["shortcutToggleCopies",2,256,true]"#, #"["shortcutToggleCopies",2,2304,1]"#,
                           #"["shortcutEnablePresentationProtection",2,2304,true]"#,
                           #"["shortcutOpenFileTray",65535,2304,true]"#, #"["shortcutOpenWindowSearch",2,2304,true,0]"#,
                           #"["theme","light"],["theme","dark"]"#, #"["opacity",0.7],["presentationProtection",true]"#,
                           #"["displaySettings.ID",false]"#, #"["toolsAudioOutput",true]"#, #"["fileTrayCopyFolders.v1",[]]"#,
                           #"["launchGroups.v1",[]]"#, #"["loginItem",true]"#, #"["future","unknown"]"#]
        let files = invalidRows.map { #"["DockEcho",1,[\#($0)]]"# } +
            ["", "Not JSON", "{}", #"["Other",1,[]]"#, #"["DockEcho",1,[]]"#,
             #"["DockEcho","1",[["theme","dark"]]]"#, #"["DockEcho",2,[["theme","dark"]]]"#,
             #"["DockEcho",1,[["theme","dark"]],false]"#, #"["DockEcho",1,[["theme","dark"]]"#]
        for file in files {
            try Data(file.utf8).write(to: url)
            XCTAssertThrowsError(try SettingsArchive.read(url), file)
        }
        XCTAssertTrue(defaults.persistentDomain(forName: suite)?.isEmpty ?? true)
    }

    func testSizeChecksBeforeAndDuringReadAndNeverOverwriteOrFollowLink() throws {
        let size = TransferFormat.maximumBytes
        let content = Data(repeating: 32, count: size * 2)
        try content.write(to: url)
        XCTAssertThrowsError(try SettingsArchive.read(url)) { XCTAssertEqual($0 as? TransferError, .oversized) }
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        XCTAssertThrowsError(try SettingsArchive.readLimited(input)) { XCTAssertEqual($0 as? TransferError, .oversized) }
        XCTAssertEqual(try input.offset(), UInt64(size + 1))
        XCTAssertThrowsError(try SettingsArchive(defaults: defaults).writeNew(url))
        XCTAssertEqual(try Data(contentsOf: url), content)
        let link = directory.appendingPathComponent("link.json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
        XCTAssertThrowsError(try SettingsArchive.read(link)) { XCTAssertEqual($0 as? TransferError, .local) }
        XCTAssertThrowsError(try SettingsArchive.read(directory))
        XCTAssertThrowsError(try SettingsArchive.read(try XCTUnwrap(URL(string: "https://example.invalid/s.json"))))
        let valid = Data(#"["DockEcho",1,[["theme","light"]]]"#.utf8)
        try (valid + Data(repeating: 32, count: size - valid.count)).write(to: url)
        XCTAssertEqual(try SettingsArchive.read(url).items, [.theme(.light)])
    }
}
