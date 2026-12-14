import AppKit
import XCTest
@testable import DockEcho

/// No event is posted, no AX element is created, and all application requests stop here.
@MainActor final class MouseFixture {
    enum Request: Equatable {
        case activate(URL, onCopy: Bool), reveal(URL), newWindow(URL), window(Int, MouseWindow.Operation)
    }

    let actions = MouseActions()
    private let suite = "DockEcho.Mouse." + UUID().uuidString
    let defaults: UserDefaults
    let item: DockItem
    var requests: [Request] = []
    var active = true
    var ids = [1, 2, 3]
    var focused = 1
    var minimized = Set<Int>()
    var windowReads = 0
    var frontReads = 0

    init(id: String = "com.google.Chrome") throws {
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".app", isDirectory: true)
        item = DockItem(id: id, url: url, name: "示例", isRunning: true, kind: .app)
        let contents = url.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let plist = ["CFBundleIdentifier": id, "CFBundlePackageType": "APPL", "CFBundleName": "示例"]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        actions.activate = { [unowned self] in requests.append(.activate($0.url, onCopy: $1 != nil)) }
        actions.newWindow = { [unowned self] in requests.append(.newWindow($0.url)); return true }
        actions.reveal = { [unowned self] in requests.append(.reveal($0)) }
        actions.isActive = { [unowned self] _ in frontReads += 1; return active }
        actions.windows = { [unowned self] app in
            XCTAssertEqual(app.url, item.url)
            windowReads += 1
            return ids.map { id in
                MouseWindow(id: id, isFocused: id == focused, isMinimized: minimized.contains(id)) {
                    [unowned self] operation in
                    XCTAssertTrue(Thread.isMainThread)
                    requests.append(.window(id, operation))
                    switch operation {
                    case .minimize: minimized.insert(id)
                    case .focus: minimized.remove(id)
                    case .maximize: break
                    }
                    return true
                }
            }
        }
    }

    func close() {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: item.url)
    }

    func reopenedDefaults() throws -> UserDefaults {
        try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    func bind(_ gesture: MouseGesture, to action: MouseAction) {
        defaults.set(action.rawValue, forKey: gesture.rawValue)
    }

    func perform(_ action: MouseAction) {
        actions.perform(action, for: item, on: NSScreen.screens.first)
    }

    func click() {
        perform(actions.singleClick(for: item, in: defaults).action)
    }
}

final class MouseActionTests: XCTestCase {
    @MainActor func testDefaultClickUsesCopyWithoutInspectingFrontAppOrWindows() throws {
        let f = try MouseFixture()
        defer { f.close() }
        f.click()
        XCTAssertEqual(f.requests, [.activate(f.item.url, onCopy: true)])
        XCTAssertEqual(f.frontReads, 0)
        XCTAssertEqual(f.windowReads, 0)
        f.bind(.click, to: .off)
        f.click()
        XCTAssertEqual(f.requests.count, 1)
    }

    @MainActor func testActiveClickOnlyRestoresTheWindowItMinimizedEvenAfterAppLosesFocus() throws {
        let f = try MouseFixture()
        defer { f.close() }
        f.bind(.activeClick, to: .toggleMinimize)
        f.minimized = [3]
        f.active = false
        f.click()
        XCTAssertEqual(f.requests, [.activate(f.item.url, onCopy: true)])
        f.active = true
        f.focused = 2
        f.click()
        XCTAssertEqual(f.minimized, [2, 3])
        f.focused = 1
        f.active = false
        f.click()
        XCTAssertEqual(f.minimized, [3])
        XCTAssertEqual(f.requests.suffix(2), [.window(2, .minimize), .window(2, .focus)])
    }

    @MainActor func testWindowGoneAndUnavailableListNeverMutateAnotherWindow() throws {
        let f = try MouseFixture()
        defer { f.close() }
        f.bind(.activeClick, to: .toggleMinimize)
        f.click()
        f.ids = [2, 3]
        f.focused = 2
        f.click()
        f.ids = [] // The receiver also reports an empty list when access is unavailable.
        f.click()
        f.perform(.maximize)
        f.perform(.nextWindow)
        XCTAssertEqual(f.requests, [.window(1, .minimize)])
        f.perform(.originalScreen)
        XCTAssertEqual(f.requests.last, .activate(f.item.url, onCopy: false))
    }

    @MainActor func testCycleWrapsAcrossFocusReorderingAndRapidEvents() throws {
        let f = try MouseFixture()
        defer { f.close() }
        f.perform(.previousWindow)
        f.focused = 3
        f.ids = [3, 1, 2]
        f.perform(.nextWindow)
        f.focused = 1
        f.perform(.nextWindow)
        f.perform(.nextWindow) // AX still reports 1.
        f.perform(.nextWindow)
        XCTAssertEqual(f.requests, [3, 1, 2, 3, 1].map { .window($0, .focus) })
        f.ids = [1]
        f.perform(.previousWindow)
        XCTAssertEqual(f.requests.count, 5)
    }

    @MainActor func testNewWindowAndFinderReceiveOnlyTheSelectedApplication() throws {
        let f = try MouseFixture()
        defer { f.close() }
        f.perform(.newWindow)
        f.perform(.reveal)
        XCTAssertEqual(f.requests, [.newWindow(f.item.url), .reveal(f.item.url)])
        let unsupported = try MouseFixture(id: "org.example.Reader")
        defer { unsupported.close() }
        unsupported.perform(.newWindow)
        XCTAssertTrue(unsupported.requests.isEmpty)
    }
}
