import AppKit
import XCTest
@testable import DockEcho

final class RunningItemTests: XCTestCase {
    private typealias Sample = RunningSample

    func testProfilesDecodeOldValuesAndRoundTripOneSelectionWithoutAffectingAnother() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let legacy: [String: Any] = ["isEnabled": false, "orientation": "left", "tileSize": 40, "autohide": true]
        defaults.set(try PropertyListSerialization.data(fromPropertyList: legacy, format: .binary, options: 0),
                     forKey: DisplayPreferenceConstants.keyPrefix + "A")
        var selected = DisplayPreferences.load(for: "A", defaults: defaults)
        XCTAssertEqual(selected, DisplayPreferences(isEnabled: false, orientation: .left, autohide: true, tileSize: 40))
        XCTAssertEqual(selected.runningItems, .mirror)
        selected.runningItems = .local
        selected.save(for: "A", defaults: defaults)
        let reopened = try XCTUnwrap(UserDefaults(suiteName: suite))
        XCTAssertEqual(DisplayPreferences.load(for: "A", defaults: reopened), selected)
        XCTAssertEqual(DisplayPreferences.load(for: "B", defaults: reopened), DisplayPreferences())
    }

    func testHiddenModeUsesTheSameLocalKeyAndLeavesOtherFieldsAndV1Alone() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let archive = SettingsArchive(defaults: defaults).items
        let key = DisplayPreferenceConstants.keyPrefix + "A"
        var profile = DisplayPreferences(recentApps: .hidden, pinSetID: UUID(), hidesRunningApps: true,
                                         excludedRunningAppIDs: ["test.editor"])
        profile.save(for: "B", defaults: defaults)
        for mode in [RunningItemMode.local, .hidden, .mirror] {
            profile.runningItems = mode
            profile.save(for: "A", defaults: defaults)
            let data = try XCTUnwrap(defaults.data(forKey: key))
            let record = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
            XCTAssertEqual(record?["runningItems"] as? String, mode.rawValue)
            XCTAssertEqual(DisplayPreferences.load(for: "A", defaults: defaults), profile)
            XCTAssertEqual(DisplayPreferences.load(for: "B", defaults: defaults).runningItems, .mirror)
            XCTAssertEqual(SettingsArchive(defaults: defaults).items, archive)
        }
        let unknown = try PropertyListSerialization.data(fromPropertyList: ["runningItems": "future", "tileSize": 48],
                                                         format: .binary, options: 0)
        defaults.set(unknown, forKey: key)
        XCTAssertEqual(DisplayPreferences.load(for: "A", defaults: defaults), DisplayPreferences(tileSize: 48))
        XCTAssertEqual(defaults.data(forKey: key), unknown)
    }

    func testWindowMovesAndAddsWithoutReorderingPinsRecentsOrTrash() {
        exercise(staticOnly: false)
        exercise(staticOnly: true)
    }

    private func exercise(staticOnly: Bool) {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: FileTrayConstants.enabledKey)
        func app(_ name: String) -> URL { URL(fileURLWithPath: "/System/Applications/\(name).app") }
        let notes = app("Notes"), messages = app("Messages"), mail = app("Mail"), photos = app("Photos")
        let noteID = DockModel.appID(for: notes), pinID = DockModel.appID(for: messages)
        let finder = TrashMenuConstants.finderID, tray = FileTrayConstants.itemID
        func entry(_ url: URL) -> [String: Any] {
            ["tile-data": ["file-data": ["_CFURLString": url.absoluteString]]]
        }
        let items = DockModel.items(settings: DockSettings(staticOnly: staticOnly), urls: [notes, messages],
                                    runningIDs: [finder, noteID, pinID], defaults: defaults) { key in
            switch key {
            case "persistent-apps": return [entry(messages), ["tile-type": "spacer-tile"], entry(mail)]
            case "recent-apps": return [entry(notes), entry(messages), entry(mail), entry(photos)]
            case "persistent-others": return [entry(URL(fileURLWithPath: "/System/Applications"))]
            default: return []
            }
        }
        let ids = items.map(\.id)
        let expected = staticOnly ? [finder, noteID, pinID, "divider-1", "/System/Applications", tray, "trash"] :
            [finder, pinID, "divider-1", DockModel.appID(for: mail), noteID, "divider-2",
             DockModel.appID(for: photos), "divider-3", "/System/Applications", tray, "trash"]
        XCTAssertEqual(ids, expected)
        XCTAssertEqual(items.filter(\.runningOnly).map(\.id), [noteID])
        let recentIDs = staticOnly ? [] : ["divider-2", DockModel.appID(for: photos)]
        XCTAssertEqual(items.filter(\.inRecentSection).map(\.id), recentIDs)
        let hidden = DockModel.contents(items, on: "A", mode: .mirror, sample: nil, recentApps: .hidden)
        XCTAssertEqual(hidden.items.map(\.id), expected.filter { !recentIDs.contains($0) })
        let left = Sample.left, right = Sample.right
        func read(_ rows: [[String: Any]], displays: [MoveDisplay] = [left, right]) -> DockWindowCounts {
            DockWindowCounts.counts(in: rows, owners: [1: noteID, 2: pinID], displays: displays)
        }
        func check(_ sample: DockWindowCounts?, _ screen: MoveDisplay, _ notes: Int, _ messages: Int,
                   fallback: Bool = false) {
            let local = DockModel.contents(items, on: screen.key, mode: .local, sample: sample)
            XCTAssertEqual(local.items, items.filter { $0.id != noteID || notes > 0 || fallback })
            XCTAssertEqual(local.counts[noteID, default: 0], notes)
            XCTAssertEqual(local.counts[pinID, default: 0], messages)
            let privateCopy = DockModel.contents(items, on: screen.key, mode: .local, sample: sample, recentApps: .hidden)
            XCTAssertEqual(privateCopy.items, local.items.filter { !recentIDs.contains($0.id) })
            XCTAssertEqual(privateCopy.counts, local.counts)
            let mirror = DockModel.contents(items, on: screen.key, mode: .mirror, sample: sample)
            XCTAssertEqual(mirror.items, items)
            XCTAssertEqual(mirror.counts, sample?.all ?? [:])
            let quiet = DockModel.contents(items, on: screen.key, mode: .hidden, sample: sample)
            XCTAssertEqual(quiet.items, items.filter { $0.id != noteID })
            XCTAssertEqual(quiet.counts[pinID], mirror.counts[pinID])
        }
        let a = Sample.row(-800), b = Sample.row(100), pin = Sample.row(10, pid: 2)
        check(read([a, pin]), left, 1, 0)
        check(read([a, pin]), right, 0, 1)
        check(read([b, pin]), left, 0, 0)
        check(read([b, pin]), right, 1, 1)
        check(read([a, b, pin]), left, 1, 0)
        check(read([a, b, pin]), right, 1, 1)
        check(read([Sample.row(50, visible: false), pin]), right, 0, 1)
        check(read([]), left, 0, 0)
        check(nil, right, 0, 0, fallback: true)
        check(read([a], displays: [right]), right, 0, 0, fallback: true)
        check(read([b], displays: [right]), left, 0, 0, fallback: true)
        let moved = Sample.screen(left.id, left.key, x: 1000)
        check(read([Sample.row(1250)], displays: [right, moved]), moved, 1, 0)
        check(read([Sample.row(1250)], displays: [right, moved]), right, 0, 0)
    }
}
