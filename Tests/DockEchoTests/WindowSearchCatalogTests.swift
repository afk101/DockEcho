import AppKit
import XCTest
@testable import DockEcho

final class WindowSearchCatalogTests: XCTestCase {
    private typealias S = PrivacySample
    private let domain = "DockEcho.SearchCatalog." + UUID().uuidString
    private lazy var defaults = UserDefaults(suiteName: domain)!
    private var screens = S.screens
    private lazy var privacy = PreviewPrivacy(defaults: defaults) { [unowned self] _ in self.screens }
    private let app = WindowSearchApp(pid: 10, bundleID: S.app, name: "编辑器")
    private let first = AXUIElementCreateApplication(10)
    private let second = AXUIElementCreateApplication(20)
    private var context: WindowSearchContext {
        WindowSearchContext(policy: privacy.policy(), destination: S.left.id, panel: S.left.frame.insetBy(dx: 10, dy: 10))
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: domain)
        super.tearDown()
    }

    func testTwoIdenticalTitlesUseTheSelectedElementAndSourceNotIndexOrText() throws {
        var elements = [first, second]
        var secondFrame = S.right.frame
        let catalog = WindowSearchCatalog(windows: { _ in elements }, frame: { element, _, _ in
            CFEqual(element, self.first) ? S.left.frame : secondFrame
        }, minimized: { CFEqual($0, self.second) }, title: { _ in "Résumé · 最终版" })
        let result = catalog.read(app, in: context) { false }
        XCTAssertEqual(result.map(\.screenLabel), ["本屏", "屏幕 2"])
        XCTAssertEqual(result.map(\.window.windowID), [0, 0])
        XCTAssertEqual(result.map(\.window.isMinimized), [false, true])
        let target = try XCTUnwrap(result.last)
        XCTAssertTrue(target.matches(["编辑", "最终", "RESUME"]))
        XCTAssertFalse(target.matches(["编辑", "初稿"]))
        elements.reverse()
        XCTAssertTrue(catalog.stillPresent(target, in: context))
        elements = [first]
        XCTAssertFalse(catalog.stillPresent(target, in: context))
        elements = [first, second]
        secondFrame = S.left.frame
        XCTAssertFalse(catalog.stillPresent(target, in: context))
        secondFrame = S.right.frame
        screens = [S.left]
        XCTAssertFalse(catalog.stillPresent(target, in: context))
    }

    func testPrivacyFiltersBeforeEnumerationAndBeforeTitles() {
        var reads = 0, titles = 0
        var frame: NSRect? = S.right.frame
        let catalog = WindowSearchCatalog(windows: { _ in reads += 1; return [self.first] },
            frame: { _, _, _ in frame }, minimized: { _ in false }, title: { _ in titles += 1; return "样本" })
        func verifyEmpty() { XCTAssertTrue(catalog.read(app, in: context) { false }.isEmpty) }
        privacy.excludeApp(S.app, true)
        verifyEmpty()
        privacy.excludeApp(S.app, false)
        privacy.paused = true
        verifyEmpty()
        privacy.paused = false
        privacy.excludeDisplay(S.left.id, true)
        verifyEmpty()
        privacy.excludeDisplay(S.left.id, false)
        XCTAssertEqual(reads, 0)
        privacy.hideMirrors = true
        verifyEmpty()
        privacy.hideMirrors = false
        privacy.excludeDisplay(S.right.id, true)
        frame = S.left.frame.offsetBy(dx: 1, dy: 0)
        verifyEmpty()
        frame = nil
        verifyEmpty()
        privacy.excludeDisplay(S.right.id, false)
        frame = S.right.frame.offsetBy(dx: 1500, dy: 0)
        verifyEmpty()
        XCTAssertEqual(reads, 4)
        XCTAssertEqual(titles, 0)
        frame = S.left.frame
        XCTAssertEqual(catalog.read(app, in: context) { false }.count, 1)
        XCTAssertEqual(titles, 1)
    }

    func testCancelledDuringGeometryWillNotReadTitleOrAnotherWindow() {
        var stopped = false
        let catalog = WindowSearchCatalog(windows: { _ in [self.first, self.second] }, frame: { _, _, _ in
            XCTAssertFalse(stopped)
            stopped = true
            return S.left.frame
        }, minimized: { _ in XCTFail(); return false }, title: { _ in XCTFail(); return "" })
        XCTAssertTrue(catalog.read(app, in: context) { stopped }.isEmpty)
        XCTAssertTrue(stopped)
    }

    func testTitleDoesNotEscapeAfterWindowCrossesOntoMirroredScreen() {
        privacy.hideMirrors = true
        var bounds = S.left.frame
        let catalog = WindowSearchCatalog(windows: { _ in [self.first] }, frame: { _, _, _ in bounds },
            minimized: { _ in false }, title: { _ in bounds = S.right.frame; return "迟到的标题" })
        XCTAssertTrue(catalog.read(app, in: context) { false }.isEmpty)
        XCTAssertEqual(bounds, S.right.frame)
    }
}
