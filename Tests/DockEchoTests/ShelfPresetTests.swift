import Combine
import XCTest
@testable import DockEcho

@MainActor
final class ShelfPresetTests: XCTestCase {
    private let suite = "DockEcho.Preset." + UUID().uuidString
    private lazy var defaults = UserDefaults(suiteName: suite)!
    private let a = DisplayChoice(id: UUID().uuidString, name: "Studio", frame: .zero)
    private let b = DisplayChoice(id: UUID().uuidString, name: "Studio", frame: .zero)

    private var domain: NSDictionary? { defaults.persistentDomain(forName: suite) as NSDictionary? }

    override func tearDown() {
        MainActor.assumeIsolated { defaults.removePersistentDomain(forName: suite) }
    }

    func testShadowIsGlobalEvenWhenPreviewingAndUndoingDisplayPresets() throws {
        let page = DisplaySettingsModel(defaults: defaults, displays: [a])
        XCTAssertEqual(page.shelfShadow, .none)
        let portable = PortableSetting.snapshot(defaults)
        for bad: Any in ["future", 1, true, ["soft"], Data([1])] {
            defaults.set(bad, forKey: DockShelfShadow.key)
            let before = domain
            XCTAssertEqual(DockStyle.load(defaults: defaults).shelfShadow, .none)
            XCTAssertEqual(domain, before)
        }
        page.resetAppearance()
        XCTAssertNil(defaults.object(forKey: DockShelfShadow.key))
        for local in [false, true] {
            page.editsDisplayShelf = local
            if local { page.customShelf.wrappedValue = true }
            let before = page.profile
            page.presetChoice.wrappedValue = .paper
            page.shelfShadow = .soft
            XCTAssertEqual(page.candidate, .paper)
            XCTAssertEqual(page.appliedPreset, .original)
            XCTAssertEqual(page.profile, before)
            XCTAssertEqual(PortableSetting.snapshot(defaults), portable)
            page.applyPreset(.paper, for: page.shelfEditID, online: [a])
            XCTAssertEqual(page.appliedPreset, .paper)
            XCTAssertEqual(page.editShelf.wrappedValue.shelfShadow, .soft)
            page.shelfShadow = .none
            page.undoPreset(for: page.shelfEditID, online: [a])
            XCTAssertEqual(page.appliedPreset, .original)
            XCTAssertEqual(page.profile, before)
            XCTAssertNil(defaults.object(forKey: DockShelfShadow.key))
        }
    }

    func testPreviewAndCancelNeverWriteAndEachCommitPublishesOnlyTheFinalStyle() {
        let page = DisplaySettingsModel(defaults: defaults, displays: [a, b])
        let original = DockStyle(appearance: DockAppearance(theme: .dark, opacity: 0, cornerRadius: 17),
                                 shelfTint: DockShelfTint(mode: .accent, strength: 19), shelfBorder: .prominent)
        page.editShelf.wrappedValue = original
        page.editAppearance.showsWindowCounts.wrappedValue = true
        page.activeAppMark = .accentLine
        XCTAssertNil(page.appliedPreset)
        let before = domain
        let names = [DisplayPreferenceConstants.didChange, DockShelfMaterial.didChange,
                     ShelfTintDefaults.didChange, DockShelfBorder.didChange]
        var events = [DisplayShelf]()
        let observer = Publishers.MergeMany(names.map { NotificationCenter.default.publisher(for: $0, object: defaults) })
            .sink { _ in events.append(DisplayShelf(DockStyle.load(defaults: self.defaults))) }
        defer { observer.cancel() }

        for preset in ShelfPreset.allCases {
            page.presetChoice.wrappedValue = preset
            XCTAssertEqual(page.candidate, preset)
            XCTAssertEqual(DisplayShelf(page.editShelf.wrappedValue), DisplayShelf(original))
            XCTAssertEqual(domain, before)
        }
        page.presetChoice.wrappedValue = nil
        page.applyPreset(.mist, for: page.shelfEditID, online: [a, b])
        XCTAssertEqual(domain, before)
        XCTAssertTrue(events.isEmpty)
        page.presetChoice.wrappedValue = .paper
        page.applyPreset(.paper, for: page.shelfEditID, online: [a, b])
        XCTAssertEqual(events, [ShelfPreset.paper.shelf])
        XCTAssertNil(page.candidate)
        XCTAssertEqual(page.appliedPreset, .paper)
        XCTAssertEqual(DisplaySettingsModel(defaults: defaults, displays: []).appliedPreset, .paper)
        XCTAssertTrue(page.appearance.showsWindowCounts)
        XCTAssertEqual(page.activeAppMark, .accentLine)
        page.presetChoice.wrappedValue = .mist
        page.presetChoice.wrappedValue = nil
        page.undoPreset(for: page.shelfEditID, online: [a, b])
        XCTAssertEqual(events, [ShelfPreset.paper.shelf, DisplayShelf(original)])
        XCTAssertNil(page.undoShelf)
        XCTAssertEqual(domain, before)
    }

    func testOnlyMostRecentApplicationIsUndoableAndEditingDoesNotResurrectIt() {
        let page = DisplaySettingsModel(defaults: defaults, displays: [a])
        XCTAssertEqual(page.appliedPreset, .original)
        for choice in [ShelfPreset.paper, .mist] {
            page.presetChoice.wrappedValue = choice
            page.applyPreset(choice, for: page.shelfEditID, online: [a])
        }
        page.editAppearance.showsWindowCounts.wrappedValue = true
        page.undoPreset(for: page.shelfEditID, online: [a])
        page.undoPreset(for: page.shelfEditID, online: [a])
        XCTAssertTrue(page.appearance.showsWindowCounts)
        XCTAssertEqual(page.appliedPreset, .paper)
        page.presetChoice.wrappedValue = .original
        page.applyPreset(.original, for: page.shelfEditID, online: [a])
        XCTAssertTrue(page.appearance.showsWindowCounts, "原样不是重置全局")
        page.editShelf.shelfTint.strength.wrappedValue = 7
        XCTAssertNil(page.appliedPreset, "隐藏的着色值也要匹配")
        page.editShelf.shelfTint.strength.wrappedValue = ShelfTintDefaults.strength
        XCTAssertEqual(page.appliedPreset, .original)
        XCTAssertNil(page.undoShelf)
        page.undoPreset(for: page.shelfEditID, online: [a])
        XCTAssertEqual(page.appliedPreset, .original)
        page.resetAppearance()
        XCTAssertTrue(page.usesDefaultAppearance)
    }

    func testLocalCommitAndUndoPreserveOtherFieldsIncludingUnreadableAndNewerData() throws {
        let key = DisplayPreferenceConstants.keyPrefix + a.id
        let original = DisplayPreferences(tileSize: 67, iconSpacing: .loose, hoverMagnification: .custom,
                                          magnificationPercent: 195, shelf: DisplayShelf(DockStyle()))
        let data = try PropertyListEncoder().encode(original)
        func fields(_ data: Data) throws -> [String: Any] {
            var record = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
            record["shelf"] = nil
            return record
        }
        var record = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        record["future"] = "unchanged"
        record["notificationBadge"] = "unknown"
        let bytes = try PropertyListSerialization.data(fromPropertyList: record, format: .binary, options: 0)
        defaults.set(bytes, forKey: key)
        let page = DisplaySettingsModel(defaults: defaults, displays: [a, b])
        let portable = PortableSetting.snapshot(defaults)
        page.editsDisplayShelf = true
        page.presetChoice.wrappedValue = .mist
        page.applyPreset(.mist, for: page.shelfEditID, online: [a, b])
        XCTAssertEqual(page.profile.shelf, ShelfPreset.mist.shelf)
        XCTAssertEqual(try fields(XCTUnwrap(defaults.data(forKey: key))) as NSDictionary, try fields(bytes) as NSDictionary)
        page.undoPreset(for: page.shelfEditID, online: [a, b])
        XCTAssertEqual(page.profile.shelf, original.shelf)
        XCTAssertEqual(try fields(XCTUnwrap(defaults.data(forKey: key))) as NSDictionary, try fields(bytes) as NSDictionary)
        XCTAssertEqual(PortableSetting.snapshot(defaults), portable)
    }

    func testRetiredControlsCannotApplyOrUndoOnAnotherDisplayOrAfterReconnect() {
        let page = DisplaySettingsModel(defaults: defaults, displays: [a, b])
        page.presetChoice.wrappedValue = .paper
        page.editsDisplayShelf = true
        XCTAssertNil(page.candidate)
        page.presetChoice.wrappedValue = .paper
        XCTAssertNil(page.candidate, "跟随全局时不可自定")
        XCTAssertNil(page.profile.shelf)
        page.customShelf.wrappedValue = true
        let stale = page.presetChoice
        let old = page.shelfEditID
        stale.wrappedValue = .paper
        page.select(b)
        page.customShelf.wrappedValue = true
        stale.wrappedValue = .mist
        XCTAssertNil(page.candidate)
        page.presetChoice.wrappedValue = .paper
        page.applyPreset(.paper, for: old, online: [a, b])
        XCTAssertEqual(page.appliedPreset, .original)
        let active = page.shelfEditID
        let before = domain
        page.applyPreset(.paper, for: active, online: [a])
        XCTAssertNil(page.selected)
        XCTAssertNil(page.candidate)
        page.refresh([b, a])
        page.presetChoice.wrappedValue = .paper
        page.applyPreset(.paper, for: active, online: [a, b])
        XCTAssertEqual(domain, before)
        page.applyPreset(.paper, for: page.shelfEditID, online: [a, b])
        XCTAssertEqual(page.appliedPreset, .paper)
        page.select(a)
        XCTAssertNil(page.undoShelf)
        page.select(b)
        page.undoPreset(for: page.shelfEditID, online: [a, b])
        XCTAssertEqual(page.appliedPreset, .paper)
        page.presetChoice.wrappedValue = .mist
        page.endEditing()
        XCTAssertNil(page.candidate)
    }

    func testConcurrentEditsAndTemporaryOrAmbiguousScreensNeverReceiveOldChanges() {
        let temporary = DisplayChoice(id: "12", name: a.name, frame: .zero)
        let page = DisplaySettingsModel(defaults: defaults, displays: [a, temporary])
        page.presetChoice.wrappedValue = .paper
        page.applyPreset(.paper, for: page.shelfEditID, online: [a])
        DockShelfBorder.none.save(defaults: defaults)
        page.undoPreset(for: page.shelfEditID, online: [a])
        XCTAssertEqual(DockShelfBorder.load(defaults: defaults), .none)
        XCTAssertNil(page.undoShelf)
        page.editsDisplayShelf = true
        page.customShelf.wrappedValue = true
        page.presetChoice.wrappedValue = .mist
        var other = page.profile
        other.shelf = ShelfPreset.original.shelf
        other.tileSize = 77
        other.save(for: a.id, defaults: defaults)
        let before = domain
        page.applyPreset(.mist, for: page.shelfEditID, online: [a])
        XCTAssertNil(page.candidate)
        page.presetChoice.wrappedValue = .mist
        page.applyPreset(.mist, for: page.shelfEditID, online: [a, a, temporary])
        XCTAssertNil(page.selected)
        page.select(temporary)
        page.presetChoice.wrappedValue = .paper
        XCTAssertNil(page.candidate)
        XCTAssertEqual(domain, before)
    }
}
