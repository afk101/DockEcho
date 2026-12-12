import AppKit
import XCTest
@testable import DockEcho

final class PinSetModelTests: XCTestCase {
    private let fixtures = ToolApplications()
    private let suite = UUID().uuidString

    override func tearDown() {
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        fixtures.clean()
    }

    func testOnlyPinsChangeAndRunningAppsAreFilteredAfterProjection() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.set(true, forKey: FileTrayConstants.enabledKey)
        let mail = try fixtures.make("邮件", identifier: "test.mail")
        let notes = try fixtures.make("备忘录", identifier: "test.notes")
        let editor = try fixtures.make("编辑器", identifier: "test.editor")
        let recent = try fixtures.make("日历", identifier: "test.calendar")
        let group = PinSet(name: "开发", applications: try [editor, notes].map { try LaunchTarget(.application, url: $0) })
        func entry(_ url: URL) -> [String: Any] {
            ["tile-data": ["file-data": ["_CFURLString": url.absoluteString]]]
        }
        func make(_ fixed: PinSet?, staticOnly: Bool = false) -> [DockItem] {
            DockModel.items(settings: DockSettings(staticOnly: staticOnly), urls: [mail, notes],
                            runningIDs: ["test.mail", "test.notes"], defaults: defaults, fixed: fixed) { key in
                switch key {
                case "persistent-apps":
                    XCTAssertNil(fixed)
                    return [entry(mail), ["tile-type": "spacer-tile"]]
                case "recent-apps": return [entry(notes), entry(recent)]
                case "persistent-others": return [entry(fixtures.root)]
                default: return []
                }
            }
        }
        let original = make(nil)
        XCTAssertTrue(original.contains { $0.kind == .spacer })
        let custom = make(group)
        XCTAssertEqual(custom.map(\.id), [TrashMenuConstants.finderID, "test.editor", "test.notes", "test.mail",
              "divider-1", "test.calendar", "divider-2", fixtures.root.path, FileTrayConstants.itemID, "trash"])
        XCTAssertEqual(custom.compactMap(\.pin), group.applications)
        XCTAssertFalse(custom[1].isRunning)
        XCTAssertTrue(custom[2].isRunning)
        XCTAssertEqual(custom.filter(\.runningOnly).map(\.url), [mail])
        XCTAssertEqual(make(PinSet(name: "空")).filter(\.runningOnly).map(\.url), [mail, notes])
        XCTAssertEqual(make(group, staticOnly: true).compactMap(\.pin), group.applications)
        XCTAssertFalse(make(nil, staticOnly: true).contains { $0.url == editor })
        let sample = DockWindowCounts.counts(in: [RunningSample.row(-550), RunningSample.row(120, pid: 2)],
            owners: [1: "test.mail", 2: "test.notes"], displays: [RunningSample.left, RunningSample.right],
            installations: [1: mail.path, 2: notes.path])
        let right = DockModel.contents(custom, on: "B", mode: .local, sample: sample)
        XCTAssertEqual(right.items, custom.filter { $0.url != mail })
        XCTAssertEqual(right.counts[custom[2].markKey], 1)
        let left = DockModel.contents(custom, on: "A", mode: .local, sample: sample)
        XCTAssertEqual(left.items, custom)
        XCTAssertNil(left.counts[custom[2].markKey])
        XCTAssertEqual(make(nil), original)
    }

    @MainActor func testRunningPeerCannotClaimPinMarksActionsOrDelayedPreview() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let a = try fixtures.make("甲/编辑器")
        let b = try fixtures.make("乙/编辑器")
        let id = "example.synthetic"
        let group = PinSet(name: "评审", applications: [try LaunchTarget(.application, url: a)])
        func make(_ urls: [URL]) -> [DockItem] {
            DockModel.items(settings: DockSettings(), urls: urls, runningIDs: [id], defaults: defaults,
                            fixed: group) { _ in [] }
        }
        let result = make([b])
        XCTAssertEqual(result.filter { $0.id == id }.map(\.url), [a])
        XCTAssertFalse(result[1].isRunning)
        let pin = make([a, b])[1]
        XCTAssertTrue(pin.isRunning)
        XCTAssertTrue(pin.matchesPin(a, identifier: id))
        XCTAssertFalse(pin.matchesPin(b, identifier: id))
        XCTAssertFalse(pin.matchesPin(a, identifier: "different"))
        let counts = DockWindowCounts.counts(in: [RunningSample.row(10), RunningSample.row(25, pid: 2)],
                                              owners: [1: id, 2: id], installations: [1: a.path, 2: b.path])
        XCTAssertEqual(counts.all[id], 2)
        XCTAssertEqual(counts.all[pin.markKey], 1)
        let actions = MouseActions()
        var activations = [URL]()
        actions.activate = { item, _ in activations.append(item.url) }
        actions.perform(.activate, for: pin, on: nil)
        XCTAssertEqual(activations, [a])
        try FileManager.default.moveItem(at: a, to: fixtures.root.appendingPathComponent("原件"))
        _ = try fixtures.make("甲/编辑器")
        XCTAssertFalse(pin.matchesPin(a, identifier: id))
        XCTAssertFalse(pin.installationCurrent)
        XCTAssertNil(ApplicationTarget(pin))
        XCTAssertFalse(AppLaunch.matches(pin))
        XCTAssertFalse(make([a, b]).contains { $0.id == id })
        actions.perform(.activate, for: pin, on: nil)
        XCTAssertEqual(activations, [a])
    }
}
