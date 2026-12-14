import SwiftUI
import XCTest
@testable import DockEcho

@MainActor
final class DisplayShelfTests: XCTestCase {
    private let suite = "DockEcho.Shelf." + UUID().uuidString
    private lazy var defaults = UserDefaults(suiteName: suite)!
    private let a = DisplayChoice(id: UUID().uuidString, name: "Studio", frame: .zero)
    private let b = DisplayChoice(id: UUID().uuidString, name: "Studio", frame: .zero)
    private let global = DockStyle(appearance: DockAppearance(theme: .light, opacity: 0.58, cornerRadius: 8),
                                   shelfTint: DockShelfTint(mode: .accent, strength: 9), shelfBorder: .thin)
    private let local = DockStyle(appearance: DockAppearance(theme: .dark, opacity: 0, cornerRadius: 17),
                                  shelfMaterial: .solid, shelfTint: DockShelfTint(mode: .custom, strength: 23),
                                  shelfBorder: .prominent)

    override func tearDown() {
        MainActor.assumeIsolated { defaults.removePersistentDomain(forName: suite) }
    }

    func testCustomizationSurvivesFollowingAndReopenWithoutCopyingGlobalFlags() throws {
        let original = DisplayPreferences(isEnabled: false, orientation: .right, autohide: true, tileSize: 48,
                                          runningItems: .local, pinSetID: UUID(), hidesRunningApps: true,
                                          excludedRunningAppIDs: ["sample.app"], notificationBadge: .hidden)
        original.save(for: a.id, defaults: defaults)
        let page = DisplaySettingsModel(defaults: defaults, displays: [a, b])
        page.editShelf.wrappedValue = global
        page.activeAppMark = .accentLine
        page.editAppearance.showsWindowCounts.wrappedValue = true
        let legacy = defaults.data(forKey: DisplayPreferenceConstants.appearanceKey)
        let snapshot = PortableSetting.snapshot(defaults)
        page.editsDisplayShelf = true
        page.editShelf.wrappedValue = local
        XCTAssertEqual(page.profile, original, "following is read-only")
        page.customShelf.wrappedValue = true
        XCTAssertEqual(page.profile.shelf, DisplayShelf(global))
        let stale = page.editShelf
        stale.wrappedValue = local
        XCTAssertTrue(page.editShelf.appearance.showsWindowCounts.wrappedValue)
        XCTAssertEqual(ActiveAppMark.load(defaults: defaults), .accentLine)
        XCTAssertEqual(defaults.data(forKey: DisplayPreferenceConstants.appearanceKey), legacy)
        XCTAssertEqual(PortableSetting.snapshot(defaults), snapshot)
        var expected = original
        expected.shelf = DisplayShelf(local)
        XCTAssertEqual(DisplayPreferences.load(for: a.id, defaults: defaults), expected)
        page.customShelf.wrappedValue = false
        page.resetAppearance()
        XCTAssertEqual(page.editShelf.wrappedValue, DockStyle())
        page.customShelf.wrappedValue = true
        stale.appearance.theme.wrappedValue = .light
        XCTAssertEqual(page.editShelf.wrappedValue, local)
        let another = DisplaySettingsModel(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)), displays: [b, a])
        another.editsDisplayShelf = true
        XCTAssertFalse(another.customShelf.wrappedValue)
        another.customShelf.wrappedValue = true
        another.editShelf.shelfBorder.wrappedValue = .none
        let staleB = another.editShelf
        another.select(a)
        staleB.appearance.theme.wrappedValue = .light
        XCTAssertEqual(another.profile, expected)
        let disconnected = another.editShelf
        let mode = another.customShelf
        another.refresh([b])
        another.refresh([b, a])
        disconnected.shelfBorder.wrappedValue = .none
        mode.wrappedValue = false
        XCTAssertEqual(another.profile, expected)
        another.edit(a).wrappedValue = DisplayPreferences()
        XCTAssertNil(defaults.object(forKey: DisplayPreferenceConstants.keyPrefix + a.id))
        another.select(b)
        XCTAssertEqual(another.editShelf.shelfBorder.wrappedValue, .none)
    }

    func testRetiredScopeCannotToggleModeAndShelfCannotChangeCounts() {
        let page = DisplaySettingsModel(defaults: defaults, displays: [a])
        page.editAppearance.showsWindowCounts.wrappedValue = true
        page.editShelf.wrappedValue = global
        XCTAssertTrue(page.appearance.showsWindowCounts)
        let staleGlobal = page.editShelf
        page.editsDisplayShelf = true
        let staleMode = page.customShelf
        page.editsDisplayShelf = false
        staleGlobal.wrappedValue = local
        XCTAssertEqual(page.appearance.theme, .light)
        page.editsDisplayShelf = true
        staleMode.wrappedValue = true
        XCTAssertNil(page.profile.shelf)
        page.customShelf.wrappedValue = true
        XCTAssertEqual(page.profile.shelf, DisplayShelf(global))
    }

    func testBadFieldsDoNotResetTheRestOrTurnAStoredNumberIntoAStableKey() throws {
        let key = DisplayPreferenceConstants.keyPrefix + a.id
        let choice = DisplayPreferences(isEnabled: false, orientation: .left, notificationBadge: .hidden,
                                        shelf: DisplayShelf(local))
        let raw = try PropertyListEncoder().encode(choice)
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: raw, format: nil) as? [String: Any])
        let fields = try XCTUnwrap(plist["shelf"] as? [String: Any])
        XCTAssertEqual(Set(fields.keys), ["isCustom", "theme", "material", "border", "opacity", "cornerRadius", "tint"])
        let badTint: [String: Any] = ["mode": "accent", "strength": 26, "custom": ["red": 1, "blue": 0, "green": 2]]
        let bad: [String: Any] = ["isCustom": "yes", "theme": "future", "opacity": -0.1, "cornerRadius": 45,
                                  "material": 1, "border": false, "tint": badTint]
        for (field, invalid) in bad {
            var record = plist
            var shelf = fields
            shelf[field] = invalid
            record["shelf"] = shelf
            let bytes = try PropertyListSerialization.data(fromPropertyList: record, format: .binary, options: 0)
            defaults.set(bytes, forKey: key)
            var expected = local
            switch field {
            case "theme": expected.appearance.theme = .system
            case "opacity": expected.appearance.opacity = 1
            case "cornerRadius": expected.appearance.cornerRadius = nil
            case "material": expected.shelfMaterial = .translucent
            case "border": expected.shelfBorder = .original
            case "tint": expected.shelfTint = DockShelfTint()
            default: break
            }
            var profile = choice
            profile.shelf = DisplayShelf(expected)
            profile.shelf?.isCustom = field != "isCustom"
            XCTAssertEqual(DisplayPreferences.load(for: a.id, defaults: defaults), profile, field)
            XCTAssertEqual(defaults.data(forKey: key), bytes)
        }
        for invalid: Any in ["future", [String: Any]()] {
            var record = plist
            record["shelf"] = invalid
            let bytes = try PropertyListSerialization.data(fromPropertyList: record, format: .binary, options: 0)
            defaults.set(bytes, forKey: key)
            var expected = choice
            expected.shelf = nil
            XCTAssertEqual(DisplayPreferences.load(for: a.id, defaults: defaults), expected)
            XCTAssertEqual(defaults.data(forKey: key), bytes)
        }
        let temporary = DisplayChoice(id: "42", name: a.name, frame: a.frame)
        defaults.set(raw, forKey: DisplayPreferenceConstants.keyPrefix + temporary.id)
        let page = DisplaySettingsModel(defaults: defaults, displays: [temporary])
        page.editsDisplayShelf = true
        page.customShelf.wrappedValue = true
        XCTAssertNil(page.profile.shelf)
        XCTAssertEqual(page.profile.orientation, .left)
        XCTAssertEqual(defaults.data(forKey: DisplayPreferenceConstants.keyPrefix + temporary.id), raw)
    }

    func testVersionOneOnlyImportsGlobalAppearance() throws {
        _ = NSApplication.shared
        global.appearance.save(defaults: defaults)
        let key = DisplayPreferenceConstants.keyPrefix + a.id
        DisplayPreferences(shelf: DisplayShelf(local)).save(for: a.id, defaults: defaults)
        let before = defaults.data(forKey: key)
        let bytes = try JSONEncoder().encode(SettingsArchive(defaults: defaults))
        let json = String(decoding: bytes, as: UTF8.self)
        for marker in [a.id, "isCustom", "prominent", "solid", "custom"] { XCTAssertFalse(json.contains(marker)) }
        let archive = try JSONDecoder().decode(SettingsArchive.self, from: bytes)
        XCTAssertEqual(archive.items.filter { $0.group == .appearance }, [.theme(.light), .opacity(0.58), .radius(8), .counts(false)])
        DockAppearance(theme: .dark, opacity: 0.33, cornerRadius: 4, showsWindowCounts: true).save(defaults: defaults)
        let plan = SettingsImport(archive: archive, settings: .isolated(defaults))
        plan.select(["theme", "opacity", "cornerRadius", "showsWindowCounts"], on: true)
        plan.confirm()
        XCTAssertEqual(DockAppearance.load(defaults: defaults), global.appearance)
        XCTAssertEqual(defaults.data(forKey: key), before)
    }

    func testChangingStylesCannotShowDisabledOrTemporarilyHiddenCopies() throws {
        let f = try OverlapFixture()
        defer { f.close() }
        let main = ScreenGeometry.displayID(f.main), left = ScreenGeometry.displayID(f.left)
        let aKey = a.id, bKey = b.id
        f.host.displayKey = { screen in
            switch ScreenGeometry.displayID(screen) {
            case main: return aKey
            case left: return bKey
            default: return "native"
            }
        }
        DisplayPreferences(isEnabled: false).save(for: aKey, defaults: f.defaults)
        let page = DisplaySettingsModel(defaults: f.defaults, displays: [a, b])
        f.copies.removeAll()
        page.editsDisplayShelf = true
        page.customShelf.wrappedValue = true
        page.editShelf.wrappedValue = local
        page.customShelf.wrappedValue = false
        XCTAssertFalse(page.profile.isEnabled)
        XCTAssertTrue(f.copies.isEmpty)
        f.host.copiesHidden = true
        page.select(b)
        page.customShelf.wrappedValue = true
        page.editShelf.wrappedValue = local
        XCTAssertTrue(f.host.copiesHidden)
        XCTAssertTrue(f.copies.isEmpty)
        f.host.copiesHidden = false
        XCTAssertEqual(Set(f.copies.keys), [left])
        XCTAssertEqual(f.copies[left]?.contentView?.appearance?.name, .darkAqua)
    }

    func testControllerResolvesBothCopiesInFullAndInPlaceUpdates() throws {
        let f = try OverlapFixture()
        defer { f.close() }
        let main = ScreenGeometry.displayID(f.main)
        let left = ScreenGeometry.displayID(f.left)
        let aKey = a.id, bKey = b.id
        var duplicate = false
        f.host.displayKey = { screen in
            switch ScreenGeometry.displayID(screen) {
            case main: return aKey
            case left: return duplicate ? aKey : bKey
            default: return "native"
            }
        }
        var reduced = false, contrast = false
        f.host.readIncreaseContrast = { contrast }
        f.host.readReduceTransparency = { reduced }
        let page = DisplaySettingsModel(defaults: f.defaults, displays: [a, b])
        page.editShelf.wrappedValue = global
        page.editsDisplayShelf = true
        page.customShelf.wrappedValue = true
        page.editShelf.wrappedValue = local
        f.apply()
        let first = try XCTUnwrap(f.copies[main]?.contentView as? DockRootView)
        let second = try XCTUnwrap(f.copies[left]?.contentView as? DockRootView)
        first.layoutSubtreeIfNeeded()
        second.layoutSubtreeIfNeeded()
        let x = try XCTUnwrap(first.subviews.compactMap { $0 as? DockShelfView }.first)
        let y = try XCTUnwrap(second.subviews.compactMap { $0 as? DockShelfView }.first)
        XCTAssertEqual(first.appearance?.name, .darkAqua)
        XCTAssertEqual(second.appearance?.name, .aqua)
        XCTAssertEqual(x.alphaValue, 1)
        XCTAssertEqual(y.alphaValue, 0.58)
        let xColor = x.subviews.last?.layer?.backgroundColor
        let tiles = try XCTUnwrap(second.icons.layer?.sublayers)
        let tile = try XCTUnwrap(tiles.first { $0.contents != nil })
        second.icons.resumeHover(atWindowPoint: NSPoint(x: tile.frame.midX, y: tile.frame.midY))
        XCTAssertTrue(second.icons.hovering, "setup: \(tile.frame) in \(second.icons.bounds)")
        page.shelfTint.mode = .none
        page.shelfBorder = .none
        page.editAppearance.opacity.wrappedValue = 0.7
        XCTAssertEqual(x.subviews.last?.layer?.backgroundColor, xColor)
        XCTAssertEqual(x.layer?.borderWidth, 1)
        XCTAssertEqual(y.layer?.borderWidth, 0)
        XCTAssertEqual(y.alphaValue, 0.7)
        page.editShelf.appearance.theme.wrappedValue = .system
        XCTAssertNil(first.appearance)
        XCTAssertEqual(second.appearance?.name, .aqua)
        page.editShelf.shelfMaterial.wrappedValue = .translucent
        func accessibility() {
            NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        }
        contrast = true
        accessibility()
        XCTAssertEqual(x.alphaValue, 0)
        XCTAssertEqual(x.layer?.borderWidth, 0)
        XCTAssertEqual(y.layer?.borderWidth, 1)
        reduced = true
        accessibility()
        XCTAssertEqual(x.alphaValue, 1)
        XCTAssertEqual(x.layer?.borderWidth, 1)
        XCTAssertEqual(y.alphaValue, 1)
        reduced = false
        contrast = false
        accessibility()
        XCTAssertEqual(x.alphaValue, 0)
        XCTAssertEqual(y.alphaValue, 0.7)
        XCTAssertEqual(y.layer?.borderWidth, 0)
        page.customShelf.wrappedValue = false
        XCTAssertEqual(x.alphaValue, 0.7)
        page.customShelf.wrappedValue = true
        XCTAssertEqual(x.alphaValue, 0)
        XCTAssertTrue(second.icons.hovering)
        XCTAssertEqual(second.icons.layer?.sublayers, tiles)
        XCTAssertNil(f.host.countRefresh)
        duplicate = true
        f.apply()
        XCTAssertEqual(x.alphaValue, 0.7)
        XCTAssertEqual(y.alphaValue, 0.7)
    }
}
